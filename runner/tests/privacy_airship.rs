use anyhow::Result;
use std::path::Path;
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct StylusHost {
    args: Vec<u8>,
    result: Vec<u8>,
}

fn call_privacy(selector: u32, u64_args: &[u64]) -> Result<u64> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/privacy_nullifier.wasm"))?;
    let mut linker = Linker::<StylusHost>::new(&engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, StylusHost>, dest: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().args.clone();
        mem.write(&mut c, dest as usize, &data).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, StylusHost>, ptr: i32, len: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().result = buf;
    })?;
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |_: Caller<'_, StylusHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, StylusHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, StylusHost>| -> i64 { 0 })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "call_contract", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32, _: i32, _: i64, _: i32| -> i32 { 0 })?;
    linker.func_wrap("vm_hooks", "read_return_data", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| -> i32 { 0 })?;

    let mut cd = selector.to_be_bytes().to_vec();
    for &v in u64_args {
        let mut word = [0u8; 32];
        word[24..32].copy_from_slice(&v.to_be_bytes());
        cd.extend_from_slice(&word);
    }
    let cd_len = cd.len() as i32;
    let mut store = Store::new(&engine, StylusHost { args: cd, ..Default::default() });
    let inst = linker.instantiate(&mut store, &module)?;
    let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    assert_eq!(entry.call(&mut store, cd_len)?, 0);
    let res = &store.data().result;
    assert_eq!(res.len(), 32);
    Ok(u64::from_be_bytes(res[24..32].try_into().unwrap()))
}

#[test]
fn test_privacy_airship_poseidon_merkle_and_nullifier_guard() -> Result<()> {
    let engine = Engine::default();
    let pure_mod = Module::from_file(&engine, Path::new("../build/helium_pure.wasm"))?;
    let mut pure_store = Store::new(&engine, ());
    let pure_inst = wasmtime::Instance::new(&mut pure_store, &pure_mod, &[])?;
    let poseidon2 = pure_inst.get_typed_func::<(i64, i64), i64>(&mut pure_store, "poseidonHash2")?;

    let secret = 0x1234_5678_9abc_def0u64;
    let idx = 1u64; // right child at level 0, left child at level 1
    let domain = 42161u64;
    let sib0 = 0xaaaa_bbbbu64;
    let sib1 = 0xcccc_ddddu64;

    let leaf = poseidon2.call(&mut pure_store, (secret as i64, idx as i64))? as u64;
    let n1 = poseidon2.call(&mut pure_store, (sib0 as i64, leaf as i64))? as u64; // dir0 = 1
    let root = poseidon2.call(&mut pure_store, (n1 as i64, sib1 as i64))? as u64; // dir1 = 0

    let exp_nullifier = call_privacy(0x7a010001, &[secret, idx, domain])?;
    assert_ne!(exp_nullifier, 0);

    // 1. Valid Merkle proof + fresh nullifier -> 1
    assert_eq!(call_privacy(0x7a010002, &[leaf, sib0, 1, sib1, 0, root])?, 1);
    assert_eq!(
        call_privacy(0x7a010003, &[secret, idx, domain, exp_nullifier, 0, sib0, 1, sib1, 0, root])?,
        1
    );

    // 2. Already spent nullifier -> MUST reject (0)
    assert_eq!(
        call_privacy(0x7a010003, &[secret, idx, domain, exp_nullifier, 1, sib0, 1, sib1, 0, root])?,
        0
    );

    // 3. Wrong domain or wrong nullifier -> MUST reject (0)
    assert_eq!(
        call_privacy(0x7a010003, &[secret, idx, domain + 1, exp_nullifier, 0, sib0, 1, sib1, 0, root])?,
        0
    );

    // 4. Tampered Merkle root -> MUST reject (0)
    assert_eq!(
        call_privacy(0x7a010003, &[secret, idx, domain, exp_nullifier, 0, sib0, 1, sib1, 0, root ^ 1])?,
        0
    );
    Ok(())
}
