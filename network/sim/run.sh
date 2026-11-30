#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
vivado_bin=${VIVADO_BIN:-/tools/Xilinx/Vivado/2024.2/bin}
mkdir -p "$root/build/network/rmii_sim"
cd "$root/build/network/rmii_sim"
"$vivado_bin/xvlog" -sv "$root/network/sim/tb_rmii_bridge.sv" \
    "$root/network/rtl/net_rmii_bridge.v" "$root"/third_party/adi_mii_to_rmii/*.v > compile.log 2>&1
"$vivado_bin/xelab" tb_rmii_bridge -dll -s bridge_xsi > elaborate.log 2>&1
export XILINX_VIVADO="$(cd "$vivado_bin/.." && pwd)"
export LD_LIBRARY_PATH="$XILINX_VIVADO/lib/lnx64.o:$XILINX_VIVADO/lib/lnx64.o/Default${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
python3 "$root/network/sim/run_xsi.py" | tee simulate.log
