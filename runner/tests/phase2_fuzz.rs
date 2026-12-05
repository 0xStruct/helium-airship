use std::path::PathBuf;
use wasmtime::{Caller, Config, Engine, Linker, Module, Store};

struct MockHost {
    calldata: Vec<u8>,
    return_data: Vec<u8>,
}

fn read_mem(caller: &mut Caller<'_, MockHost>, ptr: i32, len: usize) -> Vec<u8> {
    let mem = caller.get_export("memory").unwrap().into_memory().unwrap();
    let start = ptr as usize;
    mem.data(&*caller)[start..start + len].to_vec()
}

fn write_mem(caller: &mut Caller<'_, MockHost>, ptr: i32, bytes: &[u8]) {
    let mem = caller.get_export("memory").unwrap().into_memory().unwrap();
    let start = ptr as usize;
    mem.data_mut(caller)[start..start + bytes.len()].copy_from_slice(bytes);
}

fn setup_linker(engine: &Engine) -> Linker<MockHost> {
    let mut linker = Linker::new(engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, MockHost>, dest: i32| {
        let data = c.data().calldata.clone();
        write_mem(&mut c, dest, &data);
    }).unwrap();
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, MockHost>, ptr: i32, len: i32| {
        let data = read_mem(&mut c, ptr, len as usize);
        c.data_mut().return_data = data;
    }).unwrap();
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |_: Caller<'_, MockHost>, _: i32, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, MockHost>, _: i32, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, MockHost>, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, MockHost>, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, MockHost>, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, MockHost>| -> i64 { 1_700_000_000 }).unwrap();
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, MockHost>, _: i32, _: i32, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, MockHost>, _: i32, _: i32, _: i32| {}).unwrap();
    linker
}

fn encode_call(selector: u32, args: &[u64]) -> Vec<u8> {
    let mut out = Vec::with_capacity(4 + args.len() * 32);
    out.extend_from_slice(&selector.to_be_bytes());
    for &a in args {
        out.extend_from_slice(&[0u8; 24]);
        out.extend_from_slice(&a.to_be_bytes());
    }
    out
}

fn decode_u64(ret: &[u8]) -> u64 {
    assert_eq!(ret.len(), 32, "expected 32-byte ABI return");
    let mut buf = [0u8; 8];
    buf.copy_from_slice(&ret[24..32]);
    u64::from_be_bytes(buf)
}

fn call_wasm(engine: &Engine, module: &Module, linker: &Linker<MockHost>, selector: u32, args: &[u64]) -> (u64, u64) {
    let calldata = encode_call(selector, args);
    let len = calldata.len() as i32;
    let mut store = Store::new(engine, MockHost { calldata, return_data: Vec::new() });
    store.set_fuel(10_000_000).unwrap();
    let inst = linker.instantiate(&mut store, module).unwrap();
    let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint").unwrap();
    let status = entry.call(&mut store, len).unwrap();
    assert_eq!(status, 0, "user_entrypoint reverted for selector 0x{:08x}", selector);
    let fuel = 10_000_000 - store.get_fuel().unwrap();
    (decode_u64(&store.data().return_data), fuel)
}

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
}

#[test]
fn fuzz_vault_math_5000_cases() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/vault_math.wasm");
    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config).unwrap();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = setup_linker(&engine);

    let mut rng = Rng(0xDEAD_BEEF_CAFE_1234);
    let mut total_fuel = 0u64;
    let cases = 5_000u64;

    for i in 0..cases {
        // Keep values in range where result fits in u64 without overflow
        let total_assets = if i == 0 { 0 } else { rng.next() % 1_000_000_000_000 };
        let total_supply = if i == 1 { 0 } else { rng.next() % 1_000_000_000_000 };
        let assets = if i == 2 { 0 } else { rng.next() % (total_assets.max(1) * 2 + 100) };

        let (shares, f1) = call_wasm(&engine, &module, &linker, 0x07a2d13a, &[assets, total_assets, total_supply]);
        let exp_shares = ((assets as u128 * (total_supply as u128 + 1)) / (total_assets as u128 + 1)) as u64;
        assert_eq!(shares, exp_shares, "convertToShares mismatch at case {}", i);

        let (redeemed, f2) = call_wasm(&engine, &module, &linker, 0x679aefce, &[shares, total_assets, total_supply]);
        let exp_redeemed = ((shares as u128 * (total_assets as u128 + 1)) / (total_supply as u128 + 1)) as u64;
        assert_eq!(redeemed, exp_redeemed, "convertToAssets mismatch at case {}", i);
        assert!(redeemed <= assets, "ERC-4626 no-leak violated: {} > {}", redeemed, assets);

        let (mint_assets, f3) = call_wasm(&engine, &module, &linker, 0xb3d7f6b9, &[shares, total_assets, total_supply]);
        let num = shares as u128 * (total_assets as u128 + 1);
        let den = total_supply as u128 + 1;
        let exp_mint = ((num + den - 1) / den) as u64;
        assert_eq!(mint_assets, exp_mint, "previewMint mismatch at case {}", i);

        total_fuel += f1 + f2 + f3;
    }
    println!("VaultMath: {} calls passed, avg fuel/call = {}", cases * 3, total_fuel / (cases * 3));
}

#[test]
fn fuzz_amm_math_5000_cases() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/amm_math.wasm");
    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config).unwrap();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = setup_linker(&engine);

    let mut rng = Rng(0x1234_5678_9ABC_DEF0);
    let mut total_fuel = 0u64;
    let cases = 5_000u64;

    for i in 0..cases {
        let r_in = (rng.next() % 1_000_000_000_000).max(1);
        let r_out = (rng.next() % 1_000_000_000_000).max(1);
        let a_in = (rng.next() % r_in).max(1);
        let fee = rng.next() % 500; // 0% to 5%

        let (out, f1) = call_wasm(&engine, &module, &linker, 0x054d50d4, &[a_in, r_in, r_out, fee]);
        let a_in_fee = a_in as u128 * (10000 - fee as u128);
        let denom = r_in as u128 * 10000 + a_in_fee;
        let exp_out = ((a_in_fee * r_out as u128) / denom) as u64;
        assert_eq!(out, exp_out, "getAmountOut mismatch at case {}", i);
        assert!(out < r_out, "AMM reserve drain violated");
        // Verify constant-product k invariant on WASM output
        assert!(
            denom * (r_out - out) as u128 >= (r_in as u128) * 10000 * (r_out as u128),
            "AMM k-invariant violated at case {}", i
        );

        if out > 0 {
            let (req_in, f2) = call_wasm(&engine, &module, &linker, 0x85f8c259, &[out, r_in, r_out, fee]);
            let num = (r_in as u128) * (out as u128) * 10000;
            let d = (r_out - out) as u128 * (10000 - fee as u128);
            let exp_in = (num / d + 1) as u64;
            assert_eq!(req_in, exp_in, "getAmountIn mismatch at case {}", i);
            total_fuel += f2;
        }
        total_fuel += f1;
    }
    println!("AmmMath: {} cases passed, avg fuel/call = {}", cases, total_fuel / (cases * 2));
}

#[test]
fn fuzz_stableswap_math_1000_cases() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/stableswap_math.wasm");
    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config).unwrap();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = setup_linker(&engine);

    let mut rng = Rng(0xABCD_1234_5678_EF01);
    let mut total_fuel = 0u64;
    let cases = 1_000u64;

    for i in 0..cases {
        let x = (rng.next() % 1_000_000_000) + 1000;
        let y = (rng.next() % 1_000_000_000) + 1000;
        let amp = (rng.next() % 500) + 1;

        let (d, f1) = call_wasm(&engine, &module, &linker, 0x7b3e6a11, &[x, y, amp]);
        // Reference Curve getD in u128
        let s = x as u128 + y as u128;
        let ann = amp as u128 * 4;
        let mut ref_d = s;
        for _ in 0..64 {
            let dp1 = (ref_d * ref_d) / (2 * x as u128);
            let dp = (dp1 * ref_d) / (2 * y as u128);
            let next_d = ((ann * s + 2 * dp) * ref_d) / ((ann - 1) * ref_d + 3 * dp);
            let converged = if next_d >= ref_d { next_d - ref_d <= 1 } else { ref_d - next_d <= 1 };
            ref_d = next_d;
            if converged { break; }
        }
        assert_eq!(d, ref_d as u64, "getD mismatch at case {}", i);

        // Test getY at xNew = x + x/10
        let x_new = x + x / 10;
        let (y_out, f2) = call_wasm(&engine, &module, &linker, 0x8c4f7b22, &[x_new, d, amp]);
        assert!(y_out < y || x == y, "getY sanity check");
        assert!(y_out > 0, "getY must be positive");
        total_fuel += f1 + f2;
    }
    println!("StableswapMath: {} calls passed, avg fuel/call = {}", cases * 2, total_fuel / (cases * 2));
}

#[test]
fn fuzz_clmm_math_2000_cases() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/clmm_math.wasm");
    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config).unwrap();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = setup_linker(&engine);

    let mut rng = Rng(0x9988_7766_5544_3322);
    let mut total_fuel = 0u64;
    let cases = 2_000u64;
    let q32: u128 = 1u128 << 32;

    for i in 0..cases {
        let sa = (rng.next() % (1 << 34)) + (1 << 28);
        let sb = sa + (rng.next() % (1 << 30)) + 1;
        let liq = (rng.next() % (1 << 30)) + 1;

        let (a0_down, f1) = call_wasm(&engine, &module, &linker, 0x9d5a1c33, &[sa, sb, liq, 0]);
        let (a0_up, f2) = call_wasm(&engine, &module, &linker, 0x9d5a1c33, &[sb, sa, liq, 1]);
        assert!(a0_up >= a0_down, "CLMM amount0 roundUp >= roundDown violated at {}", i);

        let (a1_down, f3) = call_wasm(&engine, &module, &linker, 0xae6b2d44, &[sa, sb, liq, 0]);
        let (a1_up, f4) = call_wasm(&engine, &module, &linker, 0xae6b2d44, &[sb, sa, liq, 1]);
        let exp_a1_down = ((liq as u128 * (sb - sa) as u128) / q32) as u64;
        assert_eq!(a1_down, exp_a1_down, "getAmount1Delta down mismatch at {}", i);
        assert!(a1_up >= a1_down, "CLMM amount1 roundUp >= roundDown violated at {}", i);

        total_fuel += f1 + f2 + f3 + f4;
    }
    println!("ClmmMath: {} calls passed, avg fuel/call = {}", cases * 4, total_fuel / (cases * 4));
}

#[test]
fn fuzz_poseidon_500_cases() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/poseidon.wasm");
    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config).unwrap();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = setup_linker(&engine);

    const P: u128 = 0xFFFF_FFFF_0000_0001;
    let add_m = |a: u128, b: u128| -> u128 { (a + b) % P };
    let mul_m = |a: u128, b: u128| -> u128 { (a * b) % P };
    let sbox = |x: u128| -> u128 {
        let x2 = mul_m(x, x);
        let x4 = mul_m(x2, x2);
        mul_m(x4, x)
    };

    let mut rng = Rng(0x505E_1D04_CAFE_BABE);
    let mut total_fuel = 0u64;
    let cases = 500u64;
    let rc: u128 = 0x9e3779b97f4a7c15;

    for i in 0..cases {
        let left = rng.next();
        let right = rng.next();
        let (got, fuel) = call_wasm(&engine, &module, &linker, 0x5c3d2a11, &[left, right]);

        let (mut s0, mut s1, mut s2) = ((left as u128) % P, (right as u128) % P, 1u128);
        for _ in 0..8 {
            let a0 = sbox(add_m(s0, rc));
            let a1 = sbox(add_m(s1, rc + 1));
            let a2 = sbox(add_m(s2, rc + 2));
            let sum = add_m(a0, add_m(a1, a2));
            s0 = add_m(a0, sum);
            s1 = add_m(a1, sum);
            s2 = add_m(a2, sum);
        }
        assert_eq!(got, s0 as u64, "Poseidon mismatch at case {}", i);
        total_fuel += fuel;
    }
    println!("Poseidon: {} calls passed, avg fuel/call = {}", cases, total_fuel / cases);
}
