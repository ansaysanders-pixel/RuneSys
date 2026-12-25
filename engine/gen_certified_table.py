"""Generate compact, zero-stack-overhead static tables for the 1062 certified crates.io specs.

Reads the original if/else dispatch chain from a backup source (or the current vector
initializer if the backup is unavailable) and rewrites `rune_crate_engine.cpp` to use
constant-initialized POD arrays instead of 1062 std::vector temporaries on the stack.

Usage:
    python engine/gen_certified_table.py [chain_source]
"""
import re
import sys
from pathlib import Path

CPP = Path(__file__).with_name("rune_crate_engine.cpp")
BACKUP = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(
    r"C:\Users\Administrator\AppData\Local\Temp\rune_crate_engine_v137_pre_table.cpp"
)

text = CPP.read_text(encoding="utf-8")
lines = text.splitlines(keepends=True)

start = next(i for i, l in enumerate(lines) if l.startswith("struct CertifiedCrateSpec {"))
end = next(i for i, l in enumerate(lines) if l.startswith("static bool try_certified_crates_io_compat("))
fn_start = next(i for i, l in enumerate(lines) if l.startswith("static bool adapt_crate_to_runesys("))

# Parse branches from the original chain source if available
src = (BACKUP.read_text(encoding="utf-8") if BACKUP.exists() else CPP.read_text(encoding="utf-8")).splitlines()
first = next(i for i, l in enumerate(src) if l.startswith("    if (canon.empty() && (") or l.startswith("    if (m.lib_name == "))
last = next(
    i for i in range(first, len(src))
    if src[i].strip() in ("} if (canon.empty()) {", "} else {")
    and i + 1 < len(src) and src[i + 1].strip() == "return false;"
)

branches = []
i = first
while i < last:
    header = src[i].strip()
    if "canon.empty() && (" in header:
        cond = header.split("canon.empty() && (", 1)[1]
        while cond.endswith(") {"):
            cond = cond[:-1].strip()
    elif header.startswith("if ("):
        cond = header[4:-2].strip()
    elif header.startswith("} else if ("):
        cond = header[11:-2].strip()
    else:
        raise SystemExit(f"unexpected header at {i + 1}: {src[i]!r}")
    names = list(dict.fromkeys(re.findall(r'm\.(?:lib_name|name) == "([^"]+)"', cond)))
    canon = re.match(r'^\s*canon = "([^"]+)";\s*$', src[i + 1]).group(1)
    entries = []
    j = i + 3
    while j < last and src[j].strip() != "};":
        if "canon.empty()" in src[j]:
            break
        em = re.match(r'^\s*\{"([^"]+)", "([^"]+)", (\d+), (\d+)\},?\s*$', src[j])
        if not em:
            raise SystemExit(f"unexpected export at {j + 1}: {src[j]!r}")
        entries.append((em.group(1), em.group(2), int(em.group(3)), int(em.group(4))))
        j += 1
    branches.append((canon, names, entries))
    i = j + 1 if j < last and src[j].strip() == "};" else j

# Emit constant-initialized POD tables
out = [
    "struct CertifiedExportDef {\n",
    '    const char* rust_name;\n',
    '    const char* export_name;\n',
    "    size_t fn_index;\n",
    "    size_t arity;\n",
    "};\n",
    "struct CertifiedCrateDef {\n",
    '    const char* canon;\n',
    '    const char* const* names;\n',
    "    size_t name_count;\n",
    "    const CertifiedExportDef* exports;\n",
    "    size_t export_count;\n",
    "};\n\n",
]

# String pool: emit arrays of string literals indexed by name/exports
out.append("static const char* const g_certified_names[] = {\n")
for canon, names, entries in branches:
    for n in names:
        out.append(f'    "{n}",\n')
out.append("};\n\n")

out.append("static const CertifiedExportDef g_certified_exports[] = {\n")
for canon, names, entries in branches:
    for rn, en, fi, ar in entries:
        out.append(f'    {{"{rn}", "{en}", {fi}, {ar}}},\n')
out.append("};\n\n")

out.append("static const CertifiedCrateDef g_certified_crates[] = {\n")
ni = 0
ei = 0
for canon, names, entries in branches:
    out.append(
        f'    {{"{canon}", g_certified_names + {ni}, {len(names)}, g_certified_exports + {ei}, {len(entries)}}},\n'
    )
    ni += len(names)
    ei += len(entries)
out.append("};\n\n")

out += [
    "static bool find_certified_crate(const CrateManifest& m, std::string& canon,\n",
    "                                 std::vector<ExportEntry>& table) {\n",
    "    for (const auto& def : g_certified_crates) {\n",
    "        for (size_t i = 0; i < def.name_count; ++i) {\n",
    "            const char* nm = def.names[i];\n",
    "            if (m.lib_name == nm || m.name == nm) {\n",
    "                canon = def.canon;\n",
    "                for (size_t k = 0; k < def.export_count; ++k) {\n",
    "                    const auto& ex = def.exports[k];\n",
    "                    table.push_back({ex.rust_name, ex.export_name, ex.fn_index, ex.arity});\n",
    "                }\n",
    "                return true;\n",
    "            }\n",
    "        }\n",
    "    }\n",
    "    return false;\n",
    "}\n\n",
]

new_lines = lines[:start] + out + lines[end:]
# replace lookup body in try_certified_crates_io_compat
body_start = next(i for i, l in enumerate(new_lines) if "for (const auto& spec : certified_crate_specs())" in l)
body_end = next(i for i in range(body_start, len(new_lines)) if new_lines[i].strip() == "if (canon.empty()) return false;")
new_lines[body_start:body_end] = ["    if (!find_certified_crate(m, canon, table)) return false;\n"]
CPP.write_text("".join(new_lines), encoding="utf-8", newline="")
print(f"generated compact POD tables for {len(branches)} crates ({ni} names, {ei} exports)")
