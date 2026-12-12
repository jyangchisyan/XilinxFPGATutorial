"""Run the self-checking bench using Vivado's in-process simulation interface."""
import ctypes as c

design = c.CDLL("./xsim.dir/bridge_xsi/xsimk.so")
kernel = c.CDLL("libxv_simulator_kernel.so")
design.xsi_open.restype = c.c_void_p
# xsi.h defines three optional path pointers in s_xsi_setup_info.
setup = (c.c_char_p * 3)()
handle = c.c_void_p(design.xsi_open(c.byref(setup)))
if not handle:
    raise SystemExit("Cannot open bridge snapshot")
try:
    port = kernel.xsi_get_port_number(handle, b"passed")
    if port < 0:
        raise SystemExit("Testbench result port missing")
    kernel.xsi_run(handle, c.c_int64(1_200_000_000))  # 1.2 ms at 1 ps resolution
    value = (c.c_uint32 * 2)()  # Verilog aval and bval
    kernel.xsi_get_value(handle, port, value)
    if kernel.xsi_get_status(handle) != 1 or tuple(value) != (1, 0):
        raise SystemExit("FAIL: bridge testbench did not reach its success condition")
    print("PASS: TX serialization; 16 RX frames x 2 sampling edges with exactly 144 nibbles each")
finally:
    kernel.xsi_close(handle)
