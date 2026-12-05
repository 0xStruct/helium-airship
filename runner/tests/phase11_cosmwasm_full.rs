use anyhow::Result;
use std::collections::HashMap;
use std::path::Path;
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct CosmWasmHost {
    db: HashMap<Vec<u8>, Vec<u8>>,
}

fn read_region(c: &mut Caller<'_, CosmWasmHost>, reg_ptr: i32) -> Vec<u8> {
    let mem = c.get_export("memory").unwrap().into_memory().unwrap();
    let mut hdr = [0u8; 12];
    mem.read(&*c, reg_ptr as usize, &mut hdr).unwrap();
    let offset = u32::from_le_bytes(hdr[0..4].try_into().unwrap()) as usize;
    let len = u32::from_le_bytes(hdr[8..12].try_into().unwrap()) as usize;
    let mut buf = vec![0u8; len];
    mem.read(&*c, offset, &mut buf).unwrap();
    buf
}

#[test]
fn cosmwasm_v8_stateful_circuit_breaker_guardrail() -> Result<()> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/cosmwasm_circuit_breaker.wasm"))?;
    let mut linker = Linker::<CosmWasmHost>::new(&engine);

    linker.func_wrap("env", "db_read", |mut c: Caller<'_, CosmWasmHost>, key_reg: i32| -> i32 {
        let key = read_region(&mut c, key_reg);
        let val = match c.data().db.get(&key) {
            Some(v) => v.clone(),
            None => return 0,
        };
        let alloc = c.get_export("allocate").unwrap().into_func().unwrap().typed::<i32, i32>(&c).unwrap();
        let reg_ptr = alloc.call(&mut c, val.len() as i32).unwrap();
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut hdr = [0u8; 12];
        mem.read(&c, reg_ptr as usize, &mut hdr).unwrap();
        let offset = u32::from_le_bytes(hdr[0..4].try_into().unwrap()) as usize;
        mem.write(&mut c, offset, &val).unwrap();
        mem.write(&mut c, (reg_ptr + 8) as usize, &(val.len() as u32).to_le_bytes()).unwrap();
        reg_ptr
    })?;
    linker.func_wrap("env", "db_write", |mut c: Caller<'_, CosmWasmHost>, key_reg: i32, val_reg: i32| {
        let key = read_region(&mut c, key_reg);
        let val = read_region(&mut c, val_reg);
        c.data_mut().db.insert(key, val);
    })?;
    linker.func_wrap("env", "db_remove", |mut c: Caller<'_, CosmWasmHost>, key_reg: i32| {
        let key = read_region(&mut c, key_reg);
        c.data_mut().db.remove(&key);
    })?;

    let mut store = Store::new(&engine, CosmWasmHost::default());
    let inst = linker.instantiate(&mut store, &module)?;

    // Verify CosmWasm v8 interface marker
    inst.get_typed_func::<(), ()>(&mut store, "interface_version_8")?.call(&mut store, ())?;

    let set_limits = inst.get_typed_func::<(i64, i64, i64), ()>(&mut store, "set_limits")?;
    let mint = inst.get_typed_func::<(i64, i64), ()>(&mut store, "check_and_record_mint")?;
    let outflow = inst.get_typed_func::<(i64, i64), ()>(&mut store, "check_and_record_outflow")?;
    let pause = inst.get_typed_func::<i64, ()>(&mut store, "emergency_pause")?;
    let unpause = inst.get_typed_func::<i64, ()>(&mut store, "unpause")?;
    let supply = inst.get_typed_func::<(), i64>(&mut store, "global_supply")?;
    let paused = inst.get_typed_func::<(), i64>(&mut store, "is_paused")?;

    // 1. Initialize limits (admin=42, supplyCap=1_000_000, windowLimit=100_000)
    set_limits.call(&mut store, (42, 1_000_000, 100_000))?;
    assert_eq!(supply.call(&mut store, ())?, 0);
    assert_eq!(paused.call(&mut store, ())?, 0);

    // 2. Valid mint updates global_supply
    mint.call(&mut store, (1, 250_000))?;
    assert_eq!(supply.call(&mut store, ())?, 250_000);

    // 3. Replayed nonce 1 must trap
    assert!(mint.call(&mut store, (1, 10)).is_err());

    // 4. Exceeding supply cap must trap
    assert!(mint.call(&mut store, (2, 800_000)).is_err());

    // 5. Outflow within windowLimit succeeds; exceeding traps
    outflow.call(&mut store, (10, 60_000))?;
    assert!(outflow.call(&mut store, (11, 50_000)).is_err());

    // 6. Unauthorized pause traps; admin pause blocks mints; unpause resumes
    assert!(pause.call(&mut store, 99).is_err());
    pause.call(&mut store, 42)?;
    assert_eq!(paused.call(&mut store, ())?, 1);
    assert!(mint.call(&mut store, (3, 100)).is_err());
    unpause.call(&mut store, 42)?;
    mint.call(&mut store, (3, 100))?;
    assert_eq!(supply.call(&mut store, ())?, 250_100);
    Ok(())
}
