use anyhow::Result;
use std::path::Path;
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct Host {
    args: Vec<u8>,
    result: Vec<u8>,
}

fn call_stylus(wasm_path: &str, calldata: &[u8]) -> Result<Vec<u8>> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new(wasm_path))?;
    let mut linker = Linker::<Host>::new(&engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, Host>, dest: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().args.clone();
        mem.write(&mut c, dest as usize, &data).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, Host>, ptr: i32, len: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().result = buf;
    })?;
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |_: Caller<'_, Host>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, Host>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, Host>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, Host>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, Host>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, Host>| -> i64 { 0 })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, Host>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, Host>, _: i32, _: i32, _: i32| {})?;

    let mut store = Store::new(&engine, Host { args: calldata.to_vec(), result: Vec::new() });
    let instance = linker.instantiate(&mut store, &module)?;
    let entry = instance.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    let status = entry.call(&mut store, calldata.len() as i32)?;
    anyhow::ensure!(status == 0, "contract returned non-zero status {status}");
    Ok(store.data().result.clone())
}

fn encode_call(sel: u32, words_hex: &[&str]) -> Vec<u8> {
    let mut out = sel.to_be_bytes().to_vec();
    for w in words_hex {
        let bytes = hex::decode(w).expect("valid hex");
        assert_eq!(bytes.len(), 32);
        out.extend_from_slice(&bytes);
    }
    out
}

fn decode_u64_word(out: &[u8]) -> u64 {
    assert_eq!(out.len(), 32);
    u64::from_be_bytes(out[24..32].try_into().unwrap())
}

#[test]
fn kit1_ed25519_full_256bit_verification() -> Result<()> {
    let wasm = "../build/ed25519_precompile.wasm";
    let bx = "216936d3cd6e53fec0a4e231fdd6dc5c692cc7609525a7b2c9562d608f25d51a";
    let by = "6666666666666666666666666666666666666666666666666666666666666658";
    let by_bad = "6666666666666666666666666666666666666666666666666666666666666659";

    // 1. Curve membership on RFC 8032 base point B
    assert_eq!(decode_u64_word(&call_stylus(wasm, &encode_call(0xed255191, &[bx, by]))?), 1);
    assert_eq!(decode_u64_word(&call_stylus(wasm, &encode_call(0xed255191, &[bx, by_bad]))?), 0);

    // 2. Full 256-bit Ed25519 signature equation: [s]B == R + [h]A
    let rx = "0385f9db80ba84f62ea4d379b1819e81be73e5a831963f4182329ae6bc4a09e2";
    let ry = "4b7425c41d9912b5f9c15d4e545068eb296fa583bcc092a543e98b304e55e4bf";
    let ax = "64c2456540d8b57ab7341be88737310e9122efb77ea911523679fe3edc6ba8d6";
    let ay = "6f467d17fc26454a1151bbe78da064b2bfcbb16258f0d39ea234592532707a55";
    let s  = "0072ee25a58394e514d7419e7a7bcbdfebf55c13214e22d54e49d93900c40252";
    let h  = "0a3b1f2c4d5e6f8091a2b3c4d5e6f70787116635e8a935a42921fe0c4b2e2b8d";
    let s_bad = "0072ee25a58394e514d7419e7a7bcbdfebf55c13214e22d54e49d93900c40253";

    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0xed255193, &[rx, ry, ax, ay, s, h]))?),
        1,
        "valid 256-bit Ed25519 signature must verify"
    );
    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0xed255193, &[rx, ry, ax, ay, s_bad, h]))?),
        0,
        "tampered Ed25519 scalar s must be rejected"
    );

    // 3. Full Drop-In RFC 8032 verifyEd25519(pubkey32, sigR32, sigS32, msg) with on-chain decompression + SHA-512!
    let verify_rfc8032 = |pk_hex: &str, sig_hex: &str, msg: &[u8]| -> Result<u64> {
        let mut cd = 0xed255195u32.to_be_bytes().to_vec();
        cd.extend_from_slice(&hex::decode(pk_hex)?);
        cd.extend_from_slice(&hex::decode(sig_hex)?); // R (32) || S (32)
        cd.extend_from_slice(msg);
        Ok(decode_u64_word(&call_stylus(wasm, &cd)?))
    };

    // Official RFC 8032 §7.1 TEST 1 (empty message "")
    let pk1 = "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a";
    let sig1 = "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155\
                5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b";
    assert_eq!(verify_rfc8032(pk1, sig1, b"")?, 1, "RFC 8032 Test 1 (empty msg) must verify");
    assert_eq!(verify_rfc8032(pk1, sig1, b"X")?, 0, "RFC 8032 Test 1 with tampered msg must fail");

    // Official RFC 8032 §7.1 TEST 2 (1-byte message 0x72)
    let pk2 = "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c";
    let sig2 = "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da\
                085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00";
    assert_eq!(verify_rfc8032(pk2, sig2, &[0x72])?, 1, "RFC 8032 Test 2 (0x72) must verify");

    // Official RFC 8032 §7.1 TEST 3 (2-byte message 0xaf82)
    let pk3 = "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025";
    let sig3 = "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac\
                18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a";
    assert_eq!(verify_rfc8032(pk3, sig3, &[0xaf, 0x82])?, 1, "RFC 8032 Test 3 (0xaf82) must verify");
    Ok(())
}

#[test]
fn kit1_p256_webauthn_passkey_256bit_verification() -> Result<()> {
    let wasm = "../build/p256_passkey.wasm";
    let gx = "6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296";
    let gy = "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5";
    let gy_bad = "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f6";

    // 1. Curve membership on NIST P-256 generator G
    assert_eq!(decode_u64_word(&call_stylus(wasm, &encode_call(0x25600001, &[gx, gy]))?), 1);
    assert_eq!(decode_u64_word(&call_stylus(wasm, &encode_call(0x25600001, &[gx, gy_bad]))?), 0);

    // 2. Full 256-bit NIST P-256 (RFC 6979 / WebAuthn) ECDSA verification: ([u1]G + [u2]Q).x == r
    let u1 = "a9cceaf9beeb5f3ef17670f8eb7f810b486952f78536ee77f31cff76caae5841";
    let u2 = "48dc5acda3b1ad61b01f62f0ec7e692d6b6ca086e80a10b4241298ec71e7211d";
    let qx = "60fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6";
    let qy = "7903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299";
    let r  = "efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716";
    let r_bad = "efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3717";

    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0x25600003, &[u1, u2, qx, qy, r]))?),
        1,
        "valid 256-bit NIST P-256 ECDSA passkey signature must verify"
    );
    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0x25600003, &[u1, u2, qx, qy, r_bad]))?),
        0,
        "tampered P-256 r must be rejected"
    );

    // 3. Full Drop-In RIP-7212 verifyP256(hash, r, s, qx, qy) with on-chain s^(-1) mod N256!
    let hash = "af2bdbe1aa9b6ec1e2ade1d694f41fc71a831d0268e9891562113d8a62add1bf";
    let s_sig = "f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8";
    let s_bad = "f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda9";
    let zero  = "0000000000000000000000000000000000000000000000000000000000000000";

    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0x25600004, &[hash, r, s_sig, qx, qy]))?),
        1,
        "drop-in RIP-7212 verifyP256(hash, r, s, qx, qy) must verify valid RFC 6979 signature"
    );
    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0x25600004, &[hash, r, s_bad, qx, qy]))?),
        0,
        "drop-in RIP-7212 verifyP256 must reject tampered s"
    );
    assert_eq!(
        decode_u64_word(&call_stylus(wasm, &encode_call(0x25600004, &[hash, zero, s_sig, qx, qy]))?),
        0,
        "drop-in RIP-7212 verifyP256 must reject r == 0"
    );
    Ok(())
}
