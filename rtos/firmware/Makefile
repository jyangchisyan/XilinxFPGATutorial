TOOLCHAIN ?= /tools/Xilinx/Vitis/2024.2/gnu/microblaze/lin/bin/mb-
OUT := ../../build/rtos/firmware
BSP := ../../build/rtos/bsp/microblaze_0
CC := $(TOOLCHAIN)gcc
CFLAGS := -Os -g -Wall -Wextra -Werror -mlittle-endian -mcpu=v11.0 -mxl-soft-mul -mxl-soft-div -mno-xl-barrel-shift -mno-xl-reorder -I$(BSP)/include
.PHONY: all clean
all: $(OUT)/rtos.elf
# The toolchain's crt0 provides the reset/exception/interrupt vectors; the
# interrupt vector reaches FreeRTOS's _interrupt_handler from the BSP.
$(OUT)/rtos.elf: main.c net.c net.h panel.c panel.h lscript.ld $(BSP)/lib/libxil.a $(BSP)/lib/libfreertos.a $(BSP)/lib/liblwip4.a
	mkdir -p $(OUT)
	$(CC) $(CFLAGS) -Wl,-T,lscript.ld,-Map,$(OUT)/rtos.map main.c net.c panel.c -L$(BSP)/lib -Wl,--start-group -llwip4 -lfreertos -lxil -lc -lm -lgcc -Wl,--end-group -o $@
	$(TOOLCHAIN)size $@
	$(TOOLCHAIN)objdump -d $@ > $(OUT)/rtos.dis
clean:
	rm -rf $(OUT)
