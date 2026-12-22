//! Compile-time bindings for the flat, pure-u64 RuneSys DLL subset.
use proc_macro::TokenStream;

#[proc_macro]
pub fn rune_exports(args: TokenStream) -> TokenStream {
    assert!(args.is_empty(), "expected rune_exports!()");
    let source = std::fs::read_to_string(std::env::var("RUNE_SOURCE").unwrap()).unwrap();
    let mut tokens = source.split_ascii_whitespace();
    assert_eq!(tokens.next(), Some("r4"));
    let exports = tokens
        .next()
        .unwrap()
        .strip_prefix("exp[")
        .unwrap()
        .strip_suffix(']')
        .unwrap();
    let signatures: Vec<_> = tokens.filter(|t| t.contains(':')).collect();
    let mut items = String::from("impl Library {");
    for spec in exports.split(',') {
        let (name, id) = spec.split_once(':').unwrap();
        assert!(name.starts_with(|c: char| c.is_ascii_alphabetic()));
        assert!(name.bytes().all(|c| c == b'_' || c.is_ascii_alphanumeric()));
        let sig = signatures[id.parse::<usize>().unwrap()];
        let params = sig.strip_suffix(":u").expect("expected u result");
        assert!(params.len() <= 4 && params.bytes().all(|b| b == b'u'));
        let arguments = (0..params.len())
            .map(|i| format!("a{i}:u64"))
            .collect::<Vec<_>>()
            .join(",");
        let values = (0..params.len())
            .map(|i| format!("a{i}"))
            .collect::<Vec<_>>()
            .join(",");
        let types = vec!["u64"; params.len()].join(",");
        items.push_str(&format!(
            r#"
            pub fn {name}(&self, {arguments}) -> u64 {{
                let address = self.lookup(concat!("{name}", "\0").as_bytes());
                let function: unsafe extern "system" fn({types})->u64 =
                    unsafe {{ std::mem::transmute(address) }};
                unsafe {{ function({values}) }}
            }}"#
        ));
    }
    items.push('}');
    items.parse().unwrap()
}
