#![no_std]

#[panic_handler]
fn panic(_info: &core::panic::PanicInfo) -> ! {
    loop {}
}

#[link(wasm_import_module = "vm_hooks")]
extern "C" {
    fn read_args(dest: *mut u8);
    fn write_result(data: *const u8, len: usize);
    fn storage_load_bytes32(key: *const u8, dest: *mut u8);
    fn storage_cache_bytes32(key: *const u8, val: *const u8);
    fn storage_flush_cache(clear: i32);
}

#[inline(always)]
fn read_be_u64(buf: &[u8]) -> u64 {
    let mut b = [0u8; 8];
    b.copy_from_slice(&buf[24..32]);
    u64::from_be_bytes(b)
}

#[inline(always)]
fn write_be_u256_from_u64(val: u64, out: &mut [u8; 32]) {
    *out = [0u8; 32];
    out[24..32].copy_from_slice(&val.to_be_bytes());
}

#[no_mangle]
pub extern "C" fn user_entrypoint(len: usize) -> i32 {
    if len < 4 {
        return 1;
    }
    let mut calldata = [0u8; 256];
    unsafe { read_args(calldata.as_mut_ptr()) };
    let sel = u32::from_be_bytes([calldata[0], calldata[1], calldata[2], calldata[3]]);

    let mut out = [0u8; 32];
    match sel {
        // Counter: get() / increment() / add(uint256)
        0x6d4ce63c | 0xd09de08a | 0x1003e2d2 => {
            let key = [0u8; 32];
            let mut val = [0u8; 32];
            unsafe { storage_load_bytes32(key.as_ptr(), val.as_mut_ptr()) };
            let cur = read_be_u64(&val);
            let next = match sel {
                0x6d4ce63c => cur,
                0xd09de08a => cur.wrapping_add(1),
                0x1003e2d2 => {
                    if len < 36 { return 1; }
                    cur.wrapping_add(read_be_u64(&calldata[4..36]))
                }
                _ => return 1,
            };
            if sel != 0x6d4ce63c {
                write_be_u256_from_u64(next, &mut val);
                unsafe {
                    storage_cache_bytes32(key.as_ptr(), val.as_ptr());
                    storage_flush_cache(1);
                }
            }
            write_be_u256_from_u64(next, &mut out);
        }
        // VaultMath: convertToShares(assets, totalAssets, totalSupply)
        0x07a2d13a => {
            if len < 100 { return 1; }
            let a = read_be_u64(&calldata[4..36]) as u128;
            let ta = read_be_u64(&calldata[36..68]) as u128;
            let ts = read_be_u64(&calldata[68..100]) as u128;
            let res = ((a * (ts + 1)) / (ta + 1)) as u64;
            write_be_u256_from_u64(res, &mut out);
        }
        // AmmMath: getAmountOut(amountIn, reserveIn, reserveOut, feeBps)
        0x054d50d4 => {
            if len < 132 { return 1; }
            let a_in = read_be_u64(&calldata[4..36]) as u128;
            let r_in = read_be_u64(&calldata[36..68]) as u128;
            let r_out = read_be_u64(&calldata[68..100]) as u128;
            let fee = read_be_u64(&calldata[100..132]) as u128;
            let res = if r_in == 0 || r_out == 0 || fee >= 10000 || a_in == 0 {
                0
            } else {
                let a_fee = a_in * (10000 - fee);
                ((a_fee * r_out) / (r_in * 10000 + a_fee)) as u64
            };
            write_be_u256_from_u64(res, &mut out);
        }
        _ => return 1,
    }

    unsafe { write_result(out.as_ptr(), 32) };
    0
}
