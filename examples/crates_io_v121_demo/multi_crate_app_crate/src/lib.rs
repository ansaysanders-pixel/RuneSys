// Compiler Core Milestone 10 (v121.0):
// Real 3-crate diamond path dependency graph + Generic Structs & impl<T>

use dep_primitives_crate::Pair;
use dep_algo_crate::Tagged;

pub fn multi_crate_generic_demo() -> u64 {
    // 1. Generic Pair<u64> from leaf dependency crate + mutable swap()
    let mut p: Pair<u64> = dep_primitives_crate::Pair::new(10, 25);
    p.swap();
    if p.get_first() != 25 || p.get_second() != 10 {
        return 1;
    }

    // 2. Pass Pair<u64> into middle dependency crate calling leaf mix64()
    let sc = dep_algo_crate::score_pair(p);
    if sc != 941 {
        return 2;
    }

    // 3. Generic Tagged<u64> from middle dependency crate
    let t: Tagged<u64> = dep_algo_crate::Tagged::wrap(99, 7);
    if t.unwrap_item() != 99 || t.weight != 7 {
        return 3;
    }

    // 4. Generic Pair<i64> with signed negative value
    let p2: Pair<i64> = Pair::new(-12, 30);
    if (p2.first as i64) + (p2.second as i64) != 18 {
        return 4;
    }

    // 5. Cross-crate constant access from leaf crate
    if dep_primitives_crate::PRIME_MOD != 1000000007 {
        return 5;
    }

    42
}
