use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;
use wasmtime::{Caller, Engine, Linker, Module, Store};

const TAG_VOID: i64 = 2;
const TAG_U64_SMALL: u64 = 6;

fn enc_u64(v: u64) -> i64 { ((v << 8) | TAG_U64_SMALL) as i64 }
fn dec_u64(val: i64) -> u64 {
    let raw = val as u64;
    assert_eq!(raw & 0xFF, TAG_U64_SMALL, "expected Soroban U64Small tag 6");
    raw >> 8
}

struct SorobanHost {
    storage: BTreeMap<(i64, i64), i64>,
    timestamp: u64,
    authorized_addr: i64,
}

fn soroban_linker(engine: &Engine) -> Linker<SorobanHost> {
    let mut linker = Linker::<SorobanHost>::new(engine);
    linker.func_wrap("l", "0", |mut c: Caller<'_, SorobanHost>, k: i64, v: i64, t: i64| -> i64 {
        c.data_mut().storage.insert((k, t), v);
        TAG_VOID
    }).unwrap();
    linker.func_wrap("l", "1", |c: Caller<'_, SorobanHost>, k: i64, t: i64| -> i64 {
        if c.data().storage.contains_key(&(k, t)) { 1 } else { 0 }
    }).unwrap();
    linker.func_wrap("l", "2", |c: Caller<'_, SorobanHost>, k: i64, t: i64| -> i64 {
        *c.data().storage.get(&(k, t)).expect("missing storage key")
    }).unwrap();
    linker.func_wrap("x", "3", |c: Caller<'_, SorobanHost>| -> i64 {
        enc_u64(c.data().timestamp)
    }).unwrap();
    linker.func_wrap("a", "0", |c: Caller<'_, SorobanHost>, addr: i64| -> anyhow::Result<i64> {
        if addr != c.data().authorized_addr {
            anyhow::bail!("Soroban require_auth failed");
        }
        Ok(TAG_VOID)
    }).unwrap();
    linker
}

#[test]
fn soroban_stateful_circuit_breaker_and_xdr_custom_sections() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/soroban_circuit_breaker.wasm");
    let raw_bytes = fs::read(&wasm_path).unwrap();

    // Verify Soroban required custom WASM sections are present in binary
    let as_lossy = String::from_utf8_lossy(&raw_bytes);
    assert!(as_lossy.contains("contractenvmetav0"), "missing contractenvmetav0 custom section");
    assert!(as_lossy.contains("contractspecv0"), "missing contractspecv0 custom section");

    let engine = Engine::default();
    let module = Module::from_binary(&engine, &raw_bytes).unwrap();
    let linker = soroban_linker(&engine);

    let admin_val: i64 = enc_u64(0xAA01);
    let attacker_val: i64 = enc_u64(0xBB02);
    let mut store = Store::new(&engine, SorobanHost {
        storage: BTreeMap::new(),
        timestamp: 1000,
        authorized_addr: admin_val,
    });
    let inst = linker.instantiate(&mut store, &module).unwrap();

    let set_limits = inst.get_typed_func::<(i64, i64, i64, i64), i64>(&mut store, "set_limits").unwrap();
    let mint = inst.get_typed_func::<(i64, i64), i64>(&mut store, "check_and_record_mint").unwrap();
    let outflow = inst.get_typed_func::<(i64, i64), i64>(&mut store, "check_and_record_outflow").unwrap();
    let pause = inst.get_typed_func::<i64, i64>(&mut store, "emergency_pause").unwrap();
    let unpause = inst.get_typed_func::<i64, i64>(&mut store, "unpause").unwrap();
    let supply = inst.get_typed_func::<(), i64>(&mut store, "global_supply").unwrap();
    let is_paused = inst.get_typed_func::<(), i64>(&mut store, "is_paused").unwrap();
    let rem_cap = inst.get_typed_func::<(), i64>(&mut store, "remaining_window_capacity").unwrap();

    // 1. Admin sets limits: cap=1000, windowLimit=300, windowDuration=3600
    assert_eq!(set_limits.call(&mut store, (admin_val, enc_u64(1000), enc_u64(300), enc_u64(3600))).unwrap(), TAG_VOID);

    // 2. Attacker cannot overwrite limits
    store.data_mut().authorized_addr = attacker_val;
    assert!(set_limits.call(&mut store, (attacker_val, enc_u64(9999), enc_u64(9999), enc_u64(1))).is_err());
    store.data_mut().authorized_addr = admin_val;

    // 3. Mint 600 (nonce=1) -> supply=600
    assert_eq!(mint.call(&mut store, (enc_u64(1), enc_u64(600))).unwrap(), TAG_VOID);
    assert_eq!(dec_u64(supply.call(&mut store, ()).unwrap()), 600);

    // 4. Replay nonce=1 -> traps
    assert!(mint.call(&mut store, (enc_u64(1), enc_u64(100))).is_err());

    // 5. Cap breach (600 + 500 > 1000) -> traps
    assert!(mint.call(&mut store, (enc_u64(2), enc_u64(500))).is_err());

    // 6. Outflow 200 at t=1000 -> remainingWindowCapacity=100
    assert_eq!(outflow.call(&mut store, (enc_u64(3), enc_u64(200))).unwrap(), TAG_VOID);
    assert_eq!(dec_u64(rem_cap.call(&mut store, ()).unwrap()), 100);

    // 7. Window breach at t=1500 (200 + 150 > 300) -> traps
    store.data_mut().timestamp = 1500;
    assert!(outflow.call(&mut store, (enc_u64(4), enc_u64(150))).is_err());

    // 8. Window rollover at t=5000 (>= 1000 + 3600) -> succeeds, supply=250
    store.data_mut().timestamp = 5000;
    assert_eq!(outflow.call(&mut store, (enc_u64(4), enc_u64(150))).unwrap(), TAG_VOID);
    assert_eq!(dec_u64(supply.call(&mut store, ()).unwrap()), 250);

    // 9. Pause & unpause
    assert_eq!(pause.call(&mut store, admin_val).unwrap(), TAG_VOID);
    assert_eq!(dec_u64(is_paused.call(&mut store, ()).unwrap()), 1);
    assert!(mint.call(&mut store, (enc_u64(5), enc_u64(10))).is_err());
    assert_eq!(unpause.call(&mut store, admin_val).unwrap(), TAG_VOID);
    assert_eq!(dec_u64(is_paused.call(&mut store, ()).unwrap()), 0);

    println!("Stellar Soroban stateful CircuitBreaker + XDR specs: all 9 adversarial assertions passed!");
}
