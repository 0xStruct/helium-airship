import Lean
import Helium
import Contracts

open Lean
open Helium.IR
open Helium.Emit
open Helium.Stylus
open Helium.Lower

/-- Build a generic stateless Solidity ABI `user_entrypoint(argsLen: i32) -> i32`
    dispatching `(selector, numU64Args, funcIdx)` to compiled Lean functions returning `i64`. -/
def buildStatelessDispatcher (routes : List (UInt32 × Nat × Nat)) : FuncDef :=
  -- Locals: 0=argsLen (param), 1=selector (i32), 2=res (i64)
  let dispatchBranches := routes.flatMap fun (sel, nArgs, fnIdx) =>
    let minLen := 4 + nArgs * 32
    let loadArgs := (List.range nArgs).flatMap fun i =>
      emitLoadBeU64 (MemMap.calldataBase + 4 + i * 32) 24
    let callAndReturn :=
      [.localGet 0, .i32Const minLen.toUInt32, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []]
      ++ loadArgs
      ++ [.call fnIdx, .localSet 2]
      ++ emitStoreBeU256FromI64 MemMap.returnBase 2 [.localGet 2]
      ++ [ .i32Const MemMap.returnBase.toUInt32,
           .i32Const 32,
           .call HookIdx.writeResult,
           .i32Const 0,
           .ret ]
    [ .localGet 1, .i32Const sel, .i32Eq, .ifElse .empty callAndReturn [] ]

  let body : List Instr := [
    .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
    .i32Const MemMap.calldataBase.toUInt32,
    .call HookIdx.readArgs
  ] ++ emitLoadSelector ++ [.localSet 1] ++ dispatchBranches ++ [.i32Const 1]

  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i64]
    body := body }

/-- Build `user_entrypoint(argsLen: i32) -> i32` for `Counter`. -/
def buildCounterEntrypoint (incIdx addIdx : Nat) : FuncDef :=
  let loadSlot0 : List Instr := [
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 0,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 8,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 16,
    .i32Const MemMap.slotKeyPtr.toUInt32, .i64Const 0, .i64Store 3 24,
    .i32Const MemMap.slotKeyPtr.toUInt32,
    .i32Const MemMap.slotValPtr.toUInt32,
    .call HookIdx.storageLoadBytes32
  ] ++ emitLoadBeU64 MemMap.slotValPtr 24 ++ [.localSet 2]

  let storeAndReturnNewVal : List Instr :=
    emitStoreBeU256FromI64 MemMap.slotValPtr 3 [.localGet 3] ++ [
      .i32Const MemMap.slotKeyPtr.toUInt32,
      .i32Const MemMap.slotValPtr.toUInt32,
      .call HookIdx.storageCacheBytes32,
      .i32Const 1,
      .call HookIdx.storageFlushCache
    ] ++ emitStoreBeU256FromI64 MemMap.returnBase 3 [.localGet 3] ++ [
      .i32Const MemMap.returnBase.toUInt32,
      .i32Const 32,
      .call HookIdx.writeResult,
      .i32Const 0,
      .ret
    ]

  let returnCurVal : List Instr :=
    emitStoreBeU256FromI64 MemMap.returnBase 3 [.localGet 2] ++ [
      .i32Const MemMap.returnBase.toUInt32,
      .i32Const 32,
      .call HookIdx.writeResult,
      .i32Const 0,
      .ret
    ]

  let body : List Instr := [
    .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
    .i32Const MemMap.calldataBase.toUInt32,
    .call HookIdx.readArgs
  ] ++ emitLoadSelector ++ [.localSet 1] ++ loadSlot0 ++ [
    .localGet 1, .i32Const 0x6d4ce63c, .i32Eq, .ifElse .empty returnCurVal [],
    .localGet 1, .i32Const 0xd09de08a, .i32Eq,
    .ifElse .empty ([.localGet 2, .call incIdx, .localSet 3] ++ storeAndReturnNewVal) [],
    .localGet 1, .i32Const 0x1003e2d2, .i32Eq,
    .ifElse .empty (
      [.localGet 0, .i32Const 36, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
       .localGet 2]
      ++ emitLoadBeU64 (MemMap.calldataBase + 4) 24
      ++ [.call addIdx, .localSet 3]
      ++ storeAndReturnNewVal
    ) [],
    .i32Const 1
  ]

  { name := "user_entrypoint"
    sig := { params := [.i32], results := [.i32] }
    locals := [.i32, .i64, .i64]
    body := body }

private def emitContractModule (outDir wasmName solIface solName : String)
    (imports : List ImportFunc) (funcs : List FuncDef) (entryIdx : Nat)
    (methods : List AbiMethod) : IO Unit := do
  let mod : WasmModule := {
    imports := imports
    funcs := funcs
    memoryPages := 1
    exports := [
      { name := "user_entrypoint", desc := .func entryIdx },
      { name := "memory", desc := .memory 0 }
    ]
  }
  let wasmBytes := emitWasm mod
  IO.FS.writeBinFile s!"{outDir}/{wasmName}" wasmBytes
  IO.FS.writeFile s!"{outDir}/{solName}" (generateSolInterface solIface methods)
  let boundSummary := Helium.Analysis.summarizeModule mod
  IO.println s!"Emitted {outDir}/{wasmName} ({wasmBytes.size} bytes, {boundSummary}) and {outDir}/{solName}"

def main (args : List String) : IO UInt32 := do
  let outDir := args.headD "build"
  IO.FS.createDirAll outDir

  initSearchPath (← findSysroot)
  let env ← importModules #[
    { module := `Counter.Counter },
    { module := `MathCoprocessor.VaultMath },
    { module := `MathCoprocessor.AmmMath },
    { module := `MathCoprocessor.StableswapMath },
    { module := `MathCoprocessor.ClmmMath },
    { module := `MathCoprocessor.UInt256Math },
    { module := `CircuitBreaker.State },
    { module := `CircuitBreaker.WasmBuilder },
    { module := `CircuitBreaker.LcnfBreaker },
    { module := `Crypto.Poseidon },
    { module := `Crypto.Field25519 },
    { module := `Perps.RiskEngine },
    { module := `Robinhood.StockGuard },
    { module := `NearIntents.IntentPolicy },
    { module := `Privacy.NullifierVerifier }
  ] {}

  let baseIdx := standardImports.length

  -- 1. Counter
  let (counterFns, _) ← match ← compileModuleDefs env [
    ``Contracts.Counter.stepInc, ``Contracts.Counter.stepAdd
  ] baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"Counter compile error: {e}"; return 1
  let counterEntry := buildCounterEntrypoint baseIdx (baseIdx + 1)
  emitContractModule outDir "counter.wasm" "ICounter" "ICounter.sol"
    standardImports (counterFns ++ [counterEntry]) (baseIdx + 2) Contracts.Counter.abiMethods

  -- 2. VaultMath (ERC-4626)
  let vaultDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Helium.Math.mulDivUp,
    ``Contracts.MathCoprocessor.VaultMath.convertToShares,
    ``Contracts.MathCoprocessor.VaultMath.convertToAssets,
    ``Contracts.MathCoprocessor.VaultMath.previewMint,
    ``Contracts.MathCoprocessor.VaultMath.previewWithdraw
  ]
  let (vaultFns, vaultTbl) ← match ← compileModuleDefs env vaultDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"VaultMath compile error: {e}"; return 1
  let vaultEntry := buildStatelessDispatcher [
    (0x07a2d13a, 3, vaultTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToShares),
    (0x679aefce, 3, vaultTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToAssets),
    (0xb3d7f6b9, 3, vaultTbl.get! ``Contracts.MathCoprocessor.VaultMath.previewMint),
    (0x0a28a477, 3, vaultTbl.get! ``Contracts.MathCoprocessor.VaultMath.previewWithdraw)
  ]
  emitContractModule outDir "vault_math.wasm" "IVerifiedVaultMath" "IVerifiedVaultMath.sol"
    standardImports (vaultFns ++ [vaultEntry]) (baseIdx + vaultFns.length) Contracts.MathCoprocessor.VaultMath.abiMethods

  -- 3. AmmMath (Constant-Product)
  let ammDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Contracts.MathCoprocessor.AmmMath.getAmountOut,
    ``Contracts.MathCoprocessor.AmmMath.getAmountIn
  ]
  let (ammFns, ammTbl) ← match ← compileModuleDefs env ammDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"AmmMath compile error: {e}"; return 1
  let ammEntry := buildStatelessDispatcher [
    (0x054d50d4, 4, ammTbl.get! ``Contracts.MathCoprocessor.AmmMath.getAmountOut),
    (0x85f8c259, 4, ammTbl.get! ``Contracts.MathCoprocessor.AmmMath.getAmountIn)
  ]
  emitContractModule outDir "amm_math.wasm" "IVerifiedAmmMath" "IVerifiedAmmMath.sol"
    standardImports (ammFns ++ [ammEntry]) (baseIdx + ammFns.length) Contracts.MathCoprocessor.AmmMath.abiMethods

  -- 4. CircuitBreaker
  let breakerEntry := Contracts.CircuitBreaker.buildCircuitBreakerEntrypoint
  emitContractModule outDir "circuit_breaker.wasm" "ICircuitBreaker" "ICircuitBreaker.sol"
    standardImports [breakerEntry] baseIdx Contracts.CircuitBreaker.abiMethods

  -- 5. StableswapMath (Curve 2-token invariant)
  let stableDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Contracts.MathCoprocessor.StableswapMath.getDStep,
    ``Contracts.MathCoprocessor.StableswapMath.getD,
    ``Contracts.MathCoprocessor.StableswapMath.getYStep,
    ``Contracts.MathCoprocessor.StableswapMath.getY
  ]
  let (stableFns, stableTbl) ← match ← compileModuleDefs env stableDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"StableswapMath compile error: {e}"; return 1
  let stableEntry := buildStatelessDispatcher [
    (0x7b3e6a11, 3, stableTbl.get! ``Contracts.MathCoprocessor.StableswapMath.getD),
    (0x8c4f7b22, 3, stableTbl.get! ``Contracts.MathCoprocessor.StableswapMath.getY)
  ]
  emitContractModule outDir "stableswap_math.wasm" "IVerifiedStableswapMath" "IVerifiedStableswapMath.sol"
    standardImports (stableFns ++ [stableEntry]) (baseIdx + stableFns.length) Contracts.MathCoprocessor.StableswapMath.abiMethods

  -- 6. ClmmMath (Concentrated Liquidity Q32.32)
  let clmmDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Helium.Math.mulDivUp,
    ``Contracts.MathCoprocessor.ClmmMath.minU64,
    ``Contracts.MathCoprocessor.ClmmMath.maxU64,
    ``Contracts.MathCoprocessor.ClmmMath.getAmount0Delta,
    ``Contracts.MathCoprocessor.ClmmMath.getAmount1Delta
  ]
  let (clmmFns, clmmTbl) ← match ← compileModuleDefs env clmmDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"ClmmMath compile error: {e}"; return 1
  let clmmEntry := buildStatelessDispatcher [
    (0x9d5a1c33, 4, clmmTbl.get! ``Contracts.MathCoprocessor.ClmmMath.getAmount0Delta),
    (0xae6b2d44, 4, clmmTbl.get! ``Contracts.MathCoprocessor.ClmmMath.getAmount1Delta)
  ]
  emitContractModule outDir "clmm_math.wasm" "IVerifiedClmmMath" "IVerifiedClmmMath.sol"
    standardImports (clmmFns ++ [clmmEntry]) (baseIdx + clmmFns.length) Contracts.MathCoprocessor.ClmmMath.abiMethods

  -- 7. UInt256Math (Full 4-limb 256-bit add/sub/mul)
  let (u256Fns, _) ← match ← compileModuleDefs env [``Helium.Math.mul64Hi] baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"UInt256Math compile error: {e}"; return 1
  let u256Entry := Contracts.MathCoprocessor.UInt256Math.buildUInt256Entrypoint baseIdx
  emitContractModule outDir "uint256_math.wasm" "IVerifiedUInt256Math" "IVerifiedUInt256Math.sol"
    standardImports (u256Fns ++ [u256Entry]) (baseIdx + 1) Contracts.MathCoprocessor.UInt256Math.abiMethods

  -- 8. CircuitBreaker compiled directly from Lean 4 LCNF + Stylus Intrinsics
  let cbDeps := [
    ``Contracts.CircuitBreaker.Lcnf.lcnfMint,
    ``Contracts.CircuitBreaker.Lcnf.lcnfOutflow,
    ``Contracts.CircuitBreaker.Lcnf.lcnfPause,
    ``Contracts.CircuitBreaker.Lcnf.lcnfUnpause,
    ``Contracts.CircuitBreaker.Lcnf.lcnfSetLimits,
    ``Contracts.CircuitBreaker.Lcnf.lcnfGlobalSupply,
    ``Contracts.CircuitBreaker.Lcnf.lcnfIsPaused,
    ``Contracts.CircuitBreaker.Lcnf.lcnfRemainingCap
  ]
  let (cbFns, cbTbl) ← match ← compileModuleDefs env cbDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"CircuitBreaker LCNF compile error: {e}"; return 1
  let cbLcnfEntry : FuncDef :=
    let route (sel minLen : Nat) (argOffsets : List Nat) (fnName : Name) : List Instr :=
      let fnIdx := cbTbl.get! fnName
      let loads := argOffsets.flatMap fun off => emitLoadBeU64 (MemMap.calldataBase + off) 24
      [
        .localGet 1, .i32Const sel.toUInt32, .i32Eq,
        .ifElse .empty (
          [.localGet 0, .i32Const minLen.toUInt32, .i32LtU, .ifElse .empty [.i32Const 1, .ret] []]
          ++ loads ++ [.call fnIdx, .i32WrapI64, .ret]
        ) []
      ]
    let body := [
      .localGet 0, .i32Const 4, .i32LtU, .ifElse .empty [.i32Const 1, .ret] [],
      .i32Const MemMap.calldataBase.toUInt32, .call HookIdx.readArgs
    ] ++ emitLoadSelector ++ [.localSet 1]
      ++ route 0x1a2b3c4d 68 [36] ``Contracts.CircuitBreaker.Lcnf.lcnfMint
      ++ route 0x2b3c4d5e 68 [36] ``Contracts.CircuitBreaker.Lcnf.lcnfOutflow
      ++ route 0x3c4d5e6f 4  []   ``Contracts.CircuitBreaker.Lcnf.lcnfPause
      ++ route 0x3f4ba83a 4  []   ``Contracts.CircuitBreaker.Lcnf.lcnfUnpause
      ++ route 0x4d5e6f70 100 [4, 36, 68] ``Contracts.CircuitBreaker.Lcnf.lcnfSetLimits
      ++ route 0x5e6f7081 4  []   ``Contracts.CircuitBreaker.Lcnf.lcnfGlobalSupply
      ++ route 0xb187bd26 4  []   ``Contracts.CircuitBreaker.Lcnf.lcnfIsPaused
      ++ route 0x6f708192 4  []   ``Contracts.CircuitBreaker.Lcnf.lcnfRemainingCap
      ++ [.i32Const 1]
    { name := "user_entrypoint", sig := { params := [.i32], results := [.i32] }, locals := [.i32], body := body }
  emitContractModule outDir "circuit_breaker_lcnf.wasm" "ICircuitBreaker" "ICircuitBreaker.sol"
    standardImports (cbFns ++ [cbLcnfEntry]) (baseIdx + cbFns.length) Contracts.CircuitBreaker.abiMethods

  -- 9. Poseidon DIY Precompile (Goldilocks F_p, t=3, x^5 S-box)
  let posDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Contracts.Crypto.Poseidon.canon,
    ``Contracts.Crypto.Poseidon.addMod,
    ``Contracts.Crypto.Poseidon.mulMod,
    ``Contracts.Crypto.Poseidon.sbox5,
    ``Contracts.Crypto.Poseidon.mds0,
    ``Contracts.Crypto.Poseidon.mds1,
    ``Contracts.Crypto.Poseidon.mds2,
    ``Contracts.Crypto.Poseidon.poseidonPerm,
    ``Contracts.Crypto.Poseidon.poseidonHash2
  ]
  let (posFns, posTbl) ← match ← compileModuleDefs env posDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"Poseidon compile error: {e}"; return 1
  let posEntry := buildStatelessDispatcher [
    (0x5c3d2a11, 2, posTbl.get! ``Contracts.Crypto.Poseidon.poseidonHash2)
  ]
  emitContractModule outDir "poseidon.wasm" "IVerifiedPoseidon" "IVerifiedPoseidon.sol"
    standardImports (posFns ++ [posEntry]) (baseIdx + posFns.length) Contracts.Crypto.Poseidon.abiMethods

  -- 9b. Curve25519 Field Arithmetic Precompile (addMod25519 / subMod25519)
  let f25519Entry := Contracts.Crypto.Field25519.buildField25519Entrypoint
  emitContractModule outDir "field25519.wasm" "IVerifiedField25519" "IVerifiedField25519.sol"
    standardImports [f25519Entry] baseIdx Contracts.Crypto.Field25519.abiMethods

  -- 10. Multi-WASM Target #2: Pure / Browser WASM (0 host imports + TypeScript .d.ts)
  let pureDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Helium.Math.mulDivUp,
    ``Contracts.MathCoprocessor.VaultMath.convertToShares,
    ``Contracts.MathCoprocessor.VaultMath.convertToAssets,
    ``Contracts.MathCoprocessor.AmmMath.getAmountOut,
    ``Contracts.MathCoprocessor.StableswapMath.getDStep,
    ``Contracts.MathCoprocessor.StableswapMath.getD,
    ``Contracts.Crypto.Poseidon.canon,
    ``Contracts.Crypto.Poseidon.addMod,
    ``Contracts.Crypto.Poseidon.mulMod,
    ``Contracts.Crypto.Poseidon.sbox5,
    ``Contracts.Crypto.Poseidon.mds0,
    ``Contracts.Crypto.Poseidon.mds1,
    ``Contracts.Crypto.Poseidon.mds2,
    ``Contracts.Crypto.Poseidon.poseidonPerm,
    ``Contracts.Crypto.Poseidon.poseidonHash2
  ]
  let (pureFns, pureTbl) ← match ← compileModuleDefs env pureDeps 0 with
    | .ok r => pure r
    | .error e => IO.eprintln s!"PureWasm compile error: {e}"; return 1
  let pureMod := Helium.Target.PureWasm.buildPureModule pureFns [
    ("convertToShares", pureTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToShares),
    ("convertToAssets", pureTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToAssets),
    ("getAmountOut", pureTbl.get! ``Contracts.MathCoprocessor.AmmMath.getAmountOut),
    ("getD", pureTbl.get! ``Contracts.MathCoprocessor.StableswapMath.getD),
    ("poseidonHash2", pureTbl.get! ``Contracts.Crypto.Poseidon.poseidonHash2)
  ]
  let pureBytes := emitWasm pureMod
  IO.FS.writeBinFile s!"{outDir}/helium_pure.wasm" pureBytes
  let dts := Helium.Target.PureWasm.generateDts [
    ("convertToShares", ["assets", "totalAssets", "totalSupply"]),
    ("convertToAssets", ["shares", "totalAssets", "totalSupply"]),
    ("getAmountOut", ["amountIn", "reserveIn", "reserveOut", "feeBps"]),
    ("getD", ["x", "y", "amp"]),
    ("poseidonHash2", ["left", "right"])
  ]
  IO.FS.writeFile s!"{outDir}/helium_pure.d.ts" dts
  IO.println s!"Emitted {outDir}/helium_pure.wasm ({pureBytes.size} bytes, 0 imports) and {outDir}/helium_pure.d.ts"

  -- 11. Multi-WASM Target #3: Stellar Soroban Val-64 Adapter
  let sorobanBase := pureFns.length
  let soroShares := Helium.Target.Soroban.wrapSorobanU64Small "convert_to_shares" 3
    (pureTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToShares)
  let soroSwap := Helium.Target.Soroban.wrapSorobanU64Small "get_amount_out" 4
    (pureTbl.get! ``Contracts.MathCoprocessor.AmmMath.getAmountOut)
  let soroMathSpec :=
    Helium.Target.Soroban.sorobanFnSpecXdr "convert_to_shares" ["assets", "total_assets", "total_supply"] true
    ++ Helium.Target.Soroban.sorobanFnSpecXdr "get_amount_out" ["amount_in", "reserve_in", "reserve_out", "fee_bps"] true
  let soroMod : WasmModule := {
    imports := []
    funcs := pureFns ++ [soroShares, soroSwap]
    memoryPages := 1
    exports := [
      { name := "convert_to_shares", desc := .func sorobanBase },
      { name := "get_amount_out", desc := .func (sorobanBase + 1) },
      { name := "memory", desc := .memory 0 }
    ]
    customSecs := [
      ("contractenvmetav0", Helium.Target.Soroban.sorobanEnvMetaXdr 21),
      ("contractspecv0", soroMathSpec)
    ]
  }
  let soroBytes := emitWasm soroMod
  IO.FS.writeBinFile s!"{outDir}/soroban_math.wasm" soroBytes
  IO.println s!"Emitted {outDir}/soroban_math.wasm ({soroBytes.size} bytes, Soroban Val-64 ABI)"

  -- 11b. Full Stateful Stellar Soroban CircuitBreaker (with contractenvmetav0 + contractspecv0 XDR)
  let soroCbMod := Helium.Target.Soroban.buildSorobanCircuitBreakerModule
  let soroCbBytes := emitWasm soroCbMod
  IO.FS.writeBinFile s!"{outDir}/soroban_circuit_breaker.wasm" soroCbBytes
  IO.println s!"Emitted {outDir}/soroban_circuit_breaker.wasm ({soroCbBytes.size} bytes, Soroban stateful + XDR specs)"

  -- 12. Multi-WASM Target #4: CosmWasm (allocate/deallocate/interface_version_8 + math exports)
  let cwBase := pureFns.length
  let cwMod : WasmModule := {
    imports := []
    funcs := pureFns ++ [
      Helium.Target.CosmWasm.makeAllocateFn,
      Helium.Target.CosmWasm.makeDeallocateFn,
      Helium.Target.CosmWasm.makeInterfaceVersionFn
    ]
    memoryPages := 1
    exports := [
      { name := "allocate", desc := .func cwBase },
      { name := "deallocate", desc := .func (cwBase + 1) },
      { name := "interface_version_8", desc := .func (cwBase + 2) },
      { name := "convert_to_shares", desc := .func (pureTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToShares) },
      { name := "get_amount_out", desc := .func (pureTbl.get! ``Contracts.MathCoprocessor.AmmMath.getAmountOut) },
      { name := "memory", desc := .memory 0 }
    ]
  }
  let cwBytes := emitWasm cwMod
  IO.FS.writeBinFile s!"{outDir}/cosmwasm_math.wasm" cwBytes
  IO.println s!"Emitted {outDir}/cosmwasm_math.wasm ({cwBytes.size} bytes, CosmWasm v8 ABI)"

  -- 12b. Full Stateful CosmWasm v8 CircuitBreaker (4th WASM chain Twin Guardrail)
  let cwCbMod := Helium.Target.CosmWasm.buildCosmWasmCircuitBreakerModule
  let cwCbBytes := emitWasm cwCbMod
  IO.FS.writeBinFile s!"{outDir}/cosmwasm_circuit_breaker.wasm" cwCbBytes
  IO.println s!"Emitted {outDir}/cosmwasm_circuit_breaker.wasm ({cwCbBytes.size} bytes, CosmWasm v8 stateful CircuitBreaker)"

  -- 13. Multi-WASM Target #5: NEAR Protocol (env register + Borsh LE ABI)
  let nearImpLen := Helium.Target.Near.nearImports.length
  let (nearPureFns, nearTbl) ← match ← compileModuleDefs env [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Contracts.MathCoprocessor.VaultMath.convertToShares,
    ``Contracts.MathCoprocessor.AmmMath.getAmountOut
  ] nearImpLen with
    | .ok r => pure r
    | .error e => IO.eprintln s!"NEAR compile error: {e}"; return 1
  let nearWrapBase := nearImpLen + nearPureFns.length
  let nearShares := Helium.Target.Near.wrapNearBorshFn "convert_to_shares" 3
    (nearTbl.get! ``Contracts.MathCoprocessor.VaultMath.convertToShares)
  let nearSwap := Helium.Target.Near.wrapNearBorshFn "get_amount_out" 4
    (nearTbl.get! ``Contracts.MathCoprocessor.AmmMath.getAmountOut)
  let nearMod : WasmModule := {
    imports := Helium.Target.Near.nearImports
    funcs := nearPureFns ++ [nearShares, nearSwap]
    memoryPages := 1
    exports := [
      { name := "convert_to_shares", desc := .func nearWrapBase },
      { name := "get_amount_out", desc := .func (nearWrapBase + 1) },
      { name := "memory", desc := .memory 0 }
    ]
  }
  let nearBytes := emitWasm nearMod
  IO.FS.writeBinFile s!"{outDir}/near_math.wasm" nearBytes
  IO.println s!"Emitted {outDir}/near_math.wasm ({nearBytes.size} bytes, NEAR register/Borsh ABI)"

  -- 13b. Full Stateful NEAR CircuitBreaker (Twin Guardrail for Arbitrum <-> NEAR bridge)
  let nearCbMod := Helium.Target.Near.buildNearCircuitBreakerModule
  let nearCbBytes := emitWasm nearCbMod
  IO.FS.writeBinFile s!"{outDir}/near_circuit_breaker.wasm" nearCbBytes
  IO.println s!"Emitted {outDir}/near_circuit_breaker.wasm ({nearCbBytes.size} bytes, NEAR stateful CircuitBreaker)"

  -- 14. Kit 1: Verified Ed25519 Precompile & NIST P-256 (secp256r1 / WebAuthn Passkey) Precompile
  let edMod := Contracts.Crypto.Ed25519.buildEd25519Module
  emitContractModule outDir "ed25519_precompile.wasm" "IVerifiedEd25519" "IVerifiedEd25519.sol"
    edMod.imports edMod.funcs (edMod.imports.length + edMod.funcs.length - 1) Contracts.Crypto.Ed25519.abiMethods

  let p256Mod := Contracts.Crypto.Secp256r1.buildP256Module
  emitContractModule outDir "p256_passkey.wasm" "IVerifiedP256Passkey" "IVerifiedP256Passkey.sol"
    p256Mod.imports p256Mod.funcs (p256Mod.imports.length + p256Mod.funcs.length - 1) Contracts.Crypto.Secp256r1.abiMethods

  -- 15. Kit 2: Formally Verified Perps & CLOB Risk Engine (LCNF -> Stylus WASM)
  let perpsDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Helium.Math.mulDivUp,
    ``Contracts.Perps.RiskEngine.computeNotional,
    ``Contracts.Perps.RiskEngine.marginRequirement,
    ``Contracts.Perps.RiskEngine.computeEquity,
    ``Contracts.Perps.RiskEngine.isLiquidatable,
    ``Contracts.Perps.RiskEngine.maxWithdrawable,
    ``Contracts.Perps.RiskEngine.matchOrderFill,
    ``Contracts.Perps.RiskEngine.liquidationPenalty
  ]
  let (perpsFns, perpsTbl) ← match ← compileModuleDefs env perpsDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"Perps RiskEngine compile error: {e}"; return 1
  let perpsEntry := buildStatelessDispatcher [
    (0x90010001, 5, perpsTbl.get! ``Contracts.Perps.RiskEngine.computeEquity),
    (0x90010002, 6, perpsTbl.get! ``Contracts.Perps.RiskEngine.isLiquidatable),
    (0x90010003, 6, perpsTbl.get! ``Contracts.Perps.RiskEngine.maxWithdrawable),
    (0x90010004, 5, perpsTbl.get! ``Contracts.Perps.RiskEngine.matchOrderFill),
    (0x90010005, 3, perpsTbl.get! ``Contracts.Perps.RiskEngine.liquidationPenalty)
  ]
  emitContractModule outDir "perps_risk_engine.wasm" "IVerifiedPerpsRiskEngine" "IVerifiedPerpsRiskEngine.sol"
    standardImports (perpsFns ++ [perpsEntry]) (baseIdx + perpsFns.length) Contracts.Perps.RiskEngine.abiMethods

  -- 16. Stylus Cross-Contract Call (CPI) Router
  let cpiMod := Contracts.Bridge.buildStylusCpiRouterModule
  let cpiBytes := emitWasm cpiMod
  IO.FS.writeBinFile s!"{outDir}/stylus_cpi_router.wasm" cpiBytes
  IO.println s!"Emitted {outDir}/stylus_cpi_router.wasm ({cpiBytes.size} bytes, Stylus CPI call_contract + read_return_data)"

  -- 17. Robinhood Airship: Tokenized Equity Guardrails (StockGuard -> Stylus WASM)
  let rhDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Contracts.Robinhood.StockGuard.canMintStock,
    ``Contracts.Robinhood.StockGuard.checkOraclePrice,
    ``Contracts.Robinhood.StockGuard.maxBorrowableAgainstStock,
    ``Contracts.Robinhood.StockGuard.dividendPayout,
    ``Contracts.Robinhood.StockGuard.applyStockSplit
  ]
  let (rhFns, rhTbl) ← match ← compileModuleDefs env rhDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"Robinhood StockGuard compile error: {e}"; return 1
  let rhEntry := buildStatelessDispatcher [
    (0x70b10001, 4, rhTbl.get! ``Contracts.Robinhood.StockGuard.canMintStock),
    (0x70b10002, 6, rhTbl.get! ``Contracts.Robinhood.StockGuard.checkOraclePrice),
    (0x70b10003, 4, rhTbl.get! ``Contracts.Robinhood.StockGuard.maxBorrowableAgainstStock),
    (0x70b10004, 3, rhTbl.get! ``Contracts.Robinhood.StockGuard.dividendPayout),
    (0x70b10005, 3, rhTbl.get! ``Contracts.Robinhood.StockGuard.applyStockSplit)
  ]
  emitContractModule outDir "robinhood_stock_guard.wasm" "IRobinhoodStockGuard" "IRobinhoodStockGuard.sol"
    standardImports (rhFns ++ [rhEntry]) (baseIdx + rhFns.length) Contracts.Robinhood.StockGuard.abiMethods

  -- 18. NEAR Intents & Chain Signatures Airship (ONE Lean spec -> Stylus WASM + NEAR WASM)
  let intentDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Helium.Math.mulDivDown,
    ``Contracts.NearIntents.IntentPolicy.verifySwapIntent,
    ``Contracts.NearIntents.IntentPolicy.canSignMpcTx,
    ``Contracts.NearIntents.IntentPolicy.solverFeeAmount,
    ``Contracts.NearIntents.IntentPolicy.solverNetPayout
  ]
  -- 18a. Arbitrum / Robinhood Chain Stylus twin
  let (stylusIntentFns, stylusIntentTbl) ← match ← compileModuleDefs env intentDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"Stylus IntentPolicy compile error: {e}"; return 1
  let stylusIntentEntry := buildStatelessDispatcher [
    (0x1e410001, 6, stylusIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.verifySwapIntent),
    (0x1e410002, 7, stylusIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.canSignMpcTx),
    (0x1e410003, 2, stylusIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.solverFeeAmount),
    (0x1e410004, 2, stylusIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.solverNetPayout)
  ]
  emitContractModule outDir "stylus_intent_policy.wasm" "INearIntentPolicy" "INearIntentPolicy.sol"
    standardImports (stylusIntentFns ++ [stylusIntentEntry]) (baseIdx + stylusIntentFns.length)
    Contracts.NearIntents.IntentPolicy.abiMethods

  -- 18b. NEAR Protocol twin (gates v1.signer MPC Chain Signatures & Intents settlement)
  let (nearIntentFns, nearIntentTbl) ← match ← compileModuleDefs env intentDeps nearImpLen with
    | .ok r => pure r
    | .error e => IO.eprintln s!"NEAR IntentPolicy compile error: {e}"; return 1
  let nearIntentWrapBase := nearImpLen + nearIntentFns.length
  let nearVerifySwap := Helium.Target.Near.wrapNearBorshFn "verify_swap_intent" 6
    (nearIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.verifySwapIntent)
  let nearCanSignMpc := Helium.Target.Near.wrapNearBorshFn "can_sign_mpc_tx" 7
    (nearIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.canSignMpcTx)
  let nearSolverFee := Helium.Target.Near.wrapNearBorshFn "solver_fee_amount" 2
    (nearIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.solverFeeAmount)
  let nearSolverNet := Helium.Target.Near.wrapNearBorshFn "solver_net_payout" 2
    (nearIntentTbl.get! ``Contracts.NearIntents.IntentPolicy.solverNetPayout)
  let nearIntentMod : WasmModule := {
    imports := Helium.Target.Near.nearImports
    funcs := nearIntentFns ++ [nearVerifySwap, nearCanSignMpc, nearSolverFee, nearSolverNet]
    memoryPages := 1
    exports := [
      { name := "verify_swap_intent", desc := .func nearIntentWrapBase },
      { name := "can_sign_mpc_tx", desc := .func (nearIntentWrapBase + 1) },
      { name := "solver_fee_amount", desc := .func (nearIntentWrapBase + 2) },
      { name := "solver_net_payout", desc := .func (nearIntentWrapBase + 3) },
      { name := "memory", desc := .memory 0 }
    ]
  }
  let nearIntentBytes := emitWasm nearIntentMod
  IO.FS.writeBinFile s!"{outDir}/near_intent_policy.wasm" nearIntentBytes
  IO.println s!"Emitted {outDir}/near_intent_policy.wasm ({nearIntentBytes.size} bytes, NEAR register/Borsh ABI)"

  -- 18c. Stateful NEAR Chain Signatures (v1.signer) MPC Guard with promise_batch CPI
  let nearCpiLen := Helium.Target.Near.nearCpiImports.length
  let (mpcPureFns, mpcTbl) ← match ← compileModuleDefs env [
    ``Contracts.NearIntents.IntentPolicy.canSignMpcTx,
    ``Contracts.NearIntents.IntentPolicy.canSignMpcDomainTx
  ] nearCpiLen with
    | .ok r => pure r
    | .error e => IO.eprintln s!"NEAR MPC Guard compile error: {e}"; return 1
  let nearMpcGuardMod := Helium.Target.Near.buildNearMpcGuardModule mpcPureFns
    (mpcTbl.get! ``Contracts.NearIntents.IntentPolicy.canSignMpcTx)
    (mpcTbl.get! ``Contracts.NearIntents.IntentPolicy.canSignMpcDomainTx)
  let nearMpcGuardBytes := emitWasm nearMpcGuardMod
  IO.FS.writeBinFile s!"{outDir}/near_mpc_guard.wasm" nearMpcGuardBytes
  IO.println s!"Emitted {outDir}/near_mpc_guard.wasm ({nearMpcGuardBytes.size} bytes, NEAR stateful v1.signer MPC CPI Guard)"

  -- 19. Airship 5: ZK / Privacy Airship (Poseidon Merkle + Nullifier Verifier -> Stylus WASM)
  let privDeps := [
    ``Helium.Math.mul64Hi,
    ``Helium.Math.mul64Lo,
    ``Helium.Math.div128Step,
    ``Helium.Math.div128By64,
    ``Contracts.Crypto.Poseidon.canon,
    ``Contracts.Crypto.Poseidon.addMod,
    ``Contracts.Crypto.Poseidon.mulMod,
    ``Contracts.Crypto.Poseidon.sbox5,
    ``Contracts.Crypto.Poseidon.mds0,
    ``Contracts.Crypto.Poseidon.mds1,
    ``Contracts.Crypto.Poseidon.mds2,
    ``Contracts.Crypto.Poseidon.poseidonPerm,
    ``Contracts.Crypto.Poseidon.poseidonHash2,
    ``Contracts.Privacy.NullifierVerifier.computeNullifier,
    ``Contracts.Privacy.NullifierVerifier.verifyMerkleStep,
    ``Contracts.Privacy.NullifierVerifier.verifyMerklePath2,
    ``Contracts.Privacy.NullifierVerifier.canSpendNullifier
  ]
  let (privFns, privTbl) ← match ← compileModuleDefs env privDeps baseIdx with
    | .ok r => pure r
    | .error e => IO.eprintln s!"Privacy NullifierVerifier compile error: {e}"; return 1
  let privEntry := buildStatelessDispatcher [
    (0x7a010001, 3, privTbl.get! ``Contracts.Privacy.NullifierVerifier.computeNullifier),
    (0x7a010002, 6, privTbl.get! ``Contracts.Privacy.NullifierVerifier.verifyMerklePath2),
    (0x7a010003, 10, privTbl.get! ``Contracts.Privacy.NullifierVerifier.canSpendNullifier)
  ]
  emitContractModule outDir "privacy_nullifier.wasm" "IPrivacyNullifier" "IPrivacyNullifier.sol"
    standardImports (privFns ++ [privEntry]) (baseIdx + privFns.length)
    Contracts.Privacy.NullifierVerifier.abiMethods

  return 0
