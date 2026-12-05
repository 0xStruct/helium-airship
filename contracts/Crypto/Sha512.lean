import Helium.IR.WasmIR

namespace Contracts.Crypto.Sha512

open Helium.IR

/-! ### Compact Zero-LLVM FIPS 180-4 SHA-512 in WasmIR

Emits `sha512(out64: i32, msgPtr: i32, msgLen: i32)` writing the 64-byte FIPS 180-4 digest
to `out64`. Uses static scratch memory `0x6000..0x6FFF` (4 KB, zero heap).
-/

def sha512IV : List UInt64 := [
  0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
  0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179
]

def sha512K : List UInt64 := [
  0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
  0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
  0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
  0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
  0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
  0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
  0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
  0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
  0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
  0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
  0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
  0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
  0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
  0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
  0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
  0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
  0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
  0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
  0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
  0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817
]

theorem sha512K_len : sha512K.length = 80 := by decide
theorem sha512IV_len : sha512IV.length = 8 := by decide

private def rotr64 (loc : Nat) (n : UInt64) : List Instr := [
  .localGet loc, .i64Const n, .i64ShrU,
  .localGet loc, .i64Const (64 - n), .i64Shl,
  .i64Or
]

private def loadBe64From (ptrLocal : Nat) : List Instr :=
  (List.range 8).flatMap fun b =>
    let shift : UInt64 := ((7 - b) * 8).toUInt64
    let step : List Instr := [.localGet ptrLocal, .i32Load8U 0 b, .i64ExtendI32U]
      ++ (if shift == 0 then [] else [.i64Const shift, .i64Shl])
    if b == 0 then step else step ++ [.i64Or]

private def storeBe64To (ptrLocal valLocal : Nat) : List Instr :=
  (List.range 8).flatMap fun b =>
    let shift : UInt64 := ((7 - b) * 8).toUInt64
    [.localGet ptrLocal,
     .localGet valLocal] ++
    (if shift == 0 then [] else [.i64Const shift, .i64ShrU]) ++
    [.i32WrapI64, .i32Store8 0 b]

/-- Emit `sha512(out64: i32, msgPtr: i32, msgLen: i32)` in WasmIR.
    Memory scratch: `0x6000` = K[0..79] (640 B), `0x6400` = padded msg (up to 2048 B),
    `0x6C00` = W[0..79] (640 B), `0x6F00` = H[0..7] (64 B). -/
def makeSha512Fn : FuncDef :=
  let kBase : UInt32 := 0x6000
  let pBase : UInt32 := 0x6400
  let wBase : UInt32 := 0x6C00
  let hBase : UInt32 := 0x6F00
  -- params: 0=out64, 1=msgPtr, 2=msgLen
  -- locals (i32): 3=i, 4=paddedLen, 5=blkOff, 6=tmpPtr
  -- locals (i64): 7..14 = a..h, 15=t1, 16=t2, 17=s0, 18=s1, 19=tmp64
  let initK : List Instr := (sha512K.zip (List.range 80)).flatMap fun (k, i) =>
    [.i32Const (kBase + (i * 8).toUInt32), .i64Const k, .i64Store 3 0]
  let initH : List Instr := (sha512IV.zip (List.range 8)).flatMap fun (iv, i) =>
    [.i32Const (hBase + (i * 8).toUInt32), .i64Const iv, .i64Store 3 0]
  let loadWorking : List Instr := (List.range 8).flatMap fun i =>
    [.i32Const hBase, .i64Load 3 (i * 8), .localSet (7 + i)]
  let addWorking : List Instr := (List.range 8).flatMap fun i =>
    [.i32Const hBase, .i32Const hBase, .i64Load 3 (i * 8), .localGet (7 + i), .i64Add, .i64Store 3 (i * 8)]
  let writeOut : List Instr := (List.range 8).flatMap fun i =>
    [.i32Const hBase, .i64Load 3 (i * 8), .localSet 19,
     .localGet 0, .i32Const (i * 8).toUInt32, .i32Add, .localSet 6] ++ storeBe64To 6 19
  { name := "sha512"
    sig := { params := [.i32, .i32, .i32], results := [] }
    locals := [.i32, .i32, .i32, .i32] ++ List.replicate 13 .i64
    body := List.flatten [
      initK,
      initH,
      -- Copy msgLen bytes to pBase
      [.i32Const 0, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .localGet 2, .i32GeU, .brIf 1,
           .i32Const pBase, .localGet 3, .i32Add,
           .localGet 1, .localGet 3, .i32Add, .i32Load8U 0 0,
           .i32Store8 0 0,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ],
       -- Append 0x80 at pBase + msgLen
       .i32Const pBase, .localGet 2, .i32Add, .i32Const 0x80, .i32Store8 0 0,
       -- paddedLen = ((msgLen + 17 + 127) / 128) * 128 = ((msgLen + 144) & ~127)
       .localGet 2, .i32Const 144, .i32Add, .i32Const 0xFFFFFF80, .i32And, .localSet 4,
       -- Zero bytes from msgLen + 1 .. paddedLen - 1
       .localGet 2, .i32Const 1, .i32Add, .localSet 3,
       .block .empty [
         .loop .empty [
           .localGet 3, .localGet 4, .i32GeU, .brIf 1,
           .i32Const pBase, .localGet 3, .i32Add, .i32Const 0, .i32Store8 0 0,
           .localGet 3, .i32Const 1, .i32Add, .localSet 3,
           .br 0
         ]
       ],
       -- Store bit length (msgLen * 8) as 64-bit BE at pBase + paddedLen - 8
       .localGet 2, .i64ExtendI32U, .i64Const 3, .i64Shl, .localSet 19,
       .i32Const pBase, .localGet 4, .i32Add, .i32Const 8, .i32Sub, .localSet 6],
      storeBe64To 6 19,
      -- Process each 128-byte block
      [.i32Const 0, .localSet 5,
       .block .empty [
         .loop .empty (List.flatten [
           [.localGet 5, .localGet 4, .i32GeU, .brIf 1,
            -- Load W[0..15] as BE u64 from pBase + blkOff
            .i32Const 0, .localSet 3,
            .block .empty [
              .loop .empty (
                [.localGet 3, .i32Const 16, .i32GeU, .brIf 1,
                 .i32Const pBase, .localGet 5, .i32Add, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .localSet 6]
                ++ loadBe64From 6 ++
                [.localSet 19,
                 .i32Const wBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .localGet 19, .i64Store 3 0,
                 .localGet 3, .i32Const 1, .i32Add, .localSet 3,
                 .br 0]
              )
            ],
            -- Extend W[16..79]
            .i32Const 16, .localSet 3,
            .block .empty [
              .loop .empty (List.flatten [
                [.localGet 3, .i32Const 80, .i32GeU, .brIf 1,
                 -- s0 = rotr(W[i-15], 1) ^ rotr(W[i-15], 8) ^ (W[i-15] >> 7)
                 .i32Const wBase, .localGet 3, .i32Const 15, .i32Sub, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0, .localSet 19],
                rotr64 19 1, rotr64 19 8, [.i64Xor, .localGet 19, .i64Const 7, .i64ShrU, .i64Xor, .localSet 17,
                 -- s1 = rotr(W[i-2], 19) ^ rotr(W[i-2], 61) ^ (W[i-2] >> 6)
                 .i32Const wBase, .localGet 3, .i32Const 2, .i32Sub, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0, .localSet 19],
                rotr64 19 19, rotr64 19 61, [.i64Xor, .localGet 19, .i64Const 6, .i64ShrU, .i64Xor, .localSet 18,
                 -- W[i] = W[i-16] + s0 + W[i-7] + s1
                 .i32Const wBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add,
                 .i32Const wBase, .localGet 3, .i32Const 16, .i32Sub, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
                 .localGet 17, .i64Add,
                 .i32Const wBase, .localGet 3, .i32Const 7, .i32Sub, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0,
                 .i64Add, .localGet 18, .i64Add, .i64Store 3 0,
                 .localGet 3, .i32Const 1, .i32Add, .localSet 3,
                 .br 0]
              ])
            ]],
           loadWorking,
           -- 80 compression rounds
           [.i32Const 0, .localSet 3,
            .block .empty [
              .loop .empty (List.flatten [
                [.localGet 3, .i32Const 80, .i32GeU, .brIf 1],
                -- S1 = rotr(e,14) ^ rotr(e,18) ^ rotr(e,41)  (e = local 11)
                rotr64 11 14, rotr64 11 18, [.i64Xor], rotr64 11 41, [.i64Xor, .localSet 18,
                 -- ch = (e & f) ^ ((~e) & g)  (f=12, g=13)
                 .localGet 11, .localGet 12, .i64And,
                 .localGet 11, .i64Const 0xFFFFFFFFFFFFFFFF, .i64Xor, .localGet 13, .i64And, .i64Xor,
                 -- t1 = h + S1 + ch + K[i] + W[i]  (h=14)
                 .localGet 14, .i64Add, .localGet 18, .i64Add,
                 .i32Const kBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0, .i64Add,
                 .i32Const wBase, .localGet 3, .i32Const 3, .i32Shl, .i32Add, .i64Load 3 0, .i64Add,
                 .localSet 15],
                -- S0 = rotr(a,28) ^ rotr(a,34) ^ rotr(a,39)  (a = local 7)
                rotr64 7 28, rotr64 7 34, [.i64Xor], rotr64 7 39, [.i64Xor, .localSet 17,
                 -- maj = (a & b) ^ (a & c) ^ (b & c)  (a=7, b=8, c=9)
                 .localGet 7, .localGet 8, .i64And,
                 .localGet 7, .localGet 9, .i64And, .i64Xor,
                 .localGet 8, .localGet 9, .i64And, .i64Xor,
                 .localGet 17, .i64Add, .localSet 16,
                 -- Shift working vars: h=g, g=f, f=e, e=d+t1, d=c, c=b, b=a, a=t1+t2
                 .localGet 13, .localSet 14,
                 .localGet 12, .localSet 13,
                 .localGet 11, .localSet 12,
                 .localGet 10, .localGet 15, .i64Add, .localSet 11,
                 .localGet 9,  .localSet 10,
                 .localGet 8,  .localSet 9,
                 .localGet 7,  .localSet 8,
                 .localGet 15, .localGet 16, .i64Add, .localSet 7,
                 .localGet 3, .i32Const 1, .i32Add, .localSet 3,
                 .br 0]
              ])
            ]],
           addWorking,
           [.localGet 5, .i32Const 128, .i32Add, .localSet 5, .br 0]
         ])
       ]],
      writeOut
    ] }

end Contracts.Crypto.Sha512
