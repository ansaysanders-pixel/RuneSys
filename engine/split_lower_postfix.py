"""Split FnLowerer::lower_postfix's 124-branch integer-method chain into chunk methods.

Each chunk method has a small stack frame; MSVC otherwise allocates ~8 MB for all
string temporaries of the flattened chain and triggers STATUS_STACK_OVERFLOW.
Idempotent: run once on the flattened v137 source.
"""
from pathlib import Path

CPP = Path(__file__).with_name("rune_crate_engine.cpp")
lines = CPP.read_text(encoding="utf-8").splitlines(keepends=True)

start = next(i for i, l in enumerate(lines) if l.startswith('            if ((mname == "abs" || mname == "unsigned_abs")'))
end = next(i for i, l in enumerate(lines) if l == "            } {\n" and i > start)
assert lines[end + 1].strip().startswith("// v125.0 + v129.0:")

bounds = [start]
for i in range(start + 1, end):
    if lines[i].startswith("            } if ("):
        bounds.append(i)
assert len(bounds) >= 100

# Build branch bodies (each line list ends with a closing brace for its if-block)
branches = []
for k, b in enumerate(bounds):
    nxt = bounds[k + 1] if k + 1 < len(bounds) else end
    body = []
    header = lines[b]
    if k > 0:
        header = "            if (" + header[len("            } if ("):]
    body.append(header)
    for j in range(b + 1, nxt):
        body.append(lines[j].replace("                continue;", "                return true;"))
    body.append("            }\n")
    branches.append(body)

CHUNK = 12
helpers = []
calls = []
for ci in range(0, len(branches), CHUNK):
    name = f"lower_int_method_chunk{ci // CHUNK}"
    helpers.append(
        "    bool " + name + '(const std::string& mname, const std::string& lu,\n'
        "                           const std::vector<std::string>& call_u_args, ValRef& v) {\n"
    )
    for b in branches[ci : ci + CHUNK]:
        helpers.extend(b)
    helpers.append("        return false;\n    }\n\n")
    calls.append(f"{name}(mname, lu, call_u_args, v)")

insert_at = next(i for i, l in enumerate(lines) if l.startswith("    ValRef lower_postfix() {"))
replacement = ["            if (" + " ||\n                ".join(calls) + ") { continue; }\n"]
# Preserve the fallback block starting at end (replace '} {' with '{')
fallback = ["            {\n"] + lines[end + 1 :]
new_lines = lines[:insert_at] + helpers + lines[insert_at:start] + replacement + fallback + lines[end + 1 + len(fallback) - 1 :]
# Note: fallback already includes lines[end+1:] up to its closing '}' at 12261; avoid duplicating
# Recompute cleanly:
fallback_end = next(i for i in range(end, len(lines)) if lines[i] == "        }\n")
fallback = ["            {\n"] + lines[end + 1 : fallback_end]
new_lines = lines[:insert_at] + helpers + lines[insert_at:start] + replacement + fallback + lines[fallback_end:]
CPP.write_text("".join(new_lines), encoding="utf-8", newline="")
print(f"split {len(branches)} branches into {(len(branches)+CHUNK-1)//CHUNK} chunk methods")
