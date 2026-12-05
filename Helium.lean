import Helium.IR.WasmIR
import Helium.Emit.Leb128
import Helium.Emit.WasmEmit
import Helium.Stylus.VmHooks
import Helium.Stylus.Abi
import Helium.Stylus.Intrinsics
import Helium.Lower.LcnfToWasm
import Helium.Math.MulDiv
import Helium.Math.UInt256
import Helium.Analysis.InkBounds
import Helium.Target.PureWasm
import Helium.Target.Soroban
import Helium.Target.CosmWasm
import Helium.Target.Near
import Helium.Verify.WasmSemantics

namespace Helium

def version : String := "0.1.0"

end Helium
