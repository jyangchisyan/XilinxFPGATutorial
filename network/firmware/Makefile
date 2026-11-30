TOOLCHAIN ?= /tools/Xilinx/Vitis/2024.2/gnu/microblaze/lin/bin/mb-
OUT := ../../build/network/firmware
BSP := ../../build/network/bsp/microblaze_0
CC := $(TOOLCHAIN)gcc
CFLAGS := -Os -g -Wall -Wextra -Werror -mlittle-endian -mcpu=v11.0 -mxl-soft-mul -mxl-soft-div -mno-xl-barrel-shift -mno-xl-reorder -G 0 -I$(BSP)/include
.PHONY: all
all: $(OUT)/network.elf
$(OUT)/network.elf: main.c start.S linker.ld net_config.h $(BSP)/lib/libxil.a $(BSP)/lib/liblwip4.a
	mkdir -p $(OUT)
	$(CC) $(CFLAGS) -nostartfiles -Wl,--no-relax,-T,linker.ld,-Map,$(OUT)/network.map start.S main.c -L$(BSP)/lib -Wl,--start-group -llwip4 -lxil -lc -lm -lgcc -Wl,--end-group -o $@
	$(TOOLCHAIN)size $@
	$(TOOLCHAIN)objdump -d $@ > $(OUT)/network.dis
