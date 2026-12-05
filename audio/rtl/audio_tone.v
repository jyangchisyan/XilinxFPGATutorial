module audio_tone (
    input  wire CLK100MHZ,
    input  wire CPU_RESETN,
    input  wire SW0,
    output wire AUD_PWM,
    output wire AUD_SD,
    output wire LED0
);
    reg [15:0] tone_count = 16'd0;
    reg tone_high = 1'b0;
    reg [7:0] pwm_count = 8'd0;

    always @(posedge CLK100MHZ) begin
        if (!CPU_RESETN) begin
            tone_count <= 16'd0;
            tone_high <= 1'b0;
            pwm_count <= 8'd0;
        end else begin
            pwm_count <= pwm_count + 1'b1;
            if (tone_count == 16'd49999) begin
                tone_count <= 16'd0;
                tone_high <= ~tone_high;
            end else begin
                tone_count <= tone_count + 1'b1;
            end
        end
    end

    // 100 MHz / 256 = 390.625 kHz PWM. Alternating 25% and 75% duty
    // at 1 kHz creates a low-volume square-wave test tone after filtering.
    wire pwm_high = pwm_count < (tone_high ? 8'd192 : 8'd64);
    wire audio_enabled = CPU_RESETN && SW0;
    assign AUD_SD = audio_enabled;
    assign LED0 = audio_enabled;

    // Nexys A7 audio input needs open-drain drive: low or high impedance.
    OBUFT pwm_output (.I(1'b0), .T(~(audio_enabled && pwm_high)), .O(AUD_PWM));
endmodule
