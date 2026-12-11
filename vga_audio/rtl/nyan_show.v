module nyan_show (
    input wire CLK100MHZ,
    input wire CPU_RESETN,
    input wire SW0,
    output wire [3:0] VGA_R,
    output wire [3:0] VGA_G,
    output wire [3:0] VGA_B,
    output wire VGA_HS,
    output wire VGA_VS,
    output wire AUD_PWM,
    output wire AUD_SD,
    output wire LED0
);
    nyan_vga picture (
        .CLK100MHZ(CLK100MHZ), .CPU_RESETN(CPU_RESETN),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );
    nyan_music music (
        .CLK100MHZ(CLK100MHZ), .CPU_RESETN(CPU_RESETN), .SW0(SW0),
        .AUD_PWM(AUD_PWM), .AUD_SD(AUD_SD), .LED0(LED0)
    );
endmodule
