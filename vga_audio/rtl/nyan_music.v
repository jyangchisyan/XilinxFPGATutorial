module nyan_music (
    input wire CLK100MHZ,
    input wire CPU_RESETN,
    input wire SW0,
    output wire AUD_PWM,
    output wire AUD_SD,
    output wire LED0
);
    // An 8-bit PWM carrier at 390.625 kHz. The duty cycle alternates
    // between 25% and 75% at the frequency of the current melody note.
    reg [7:0] pwm_count = 0;
    reg [23:0] step_count = 0;
    reg [5:0] step = 0;
    reg [16:0] phase_count = 0;
    reg phase_high = 0;
    reg [16:0] half_period;
    always @* begin
        case (step)
            // A short repeating chiptune arrangement of the Nyan Cat hook.
             0: half_period = 17'd90192;  // C#5
             1: half_period = 17'd80354;  // D#5
             2: half_period = 17'd67568;  // F#5
             3: half_period = 17'd60196;  // G#5
             4: half_period = 17'd80354;
             5: half_period = 17'd67568;
             6: half_period = 17'd90192;
             7: half_period = 17'd0;
             8: half_period = 17'd90192;
             9: half_period = 17'd80354;
            10: half_period = 17'd67568;
            11: half_period = 17'd60196;
            12: half_period = 17'd80354;
            13: half_period = 17'd67568;
            14: half_period = 17'd90192;
            15: half_period = 17'd85131;  // D5
            16: half_period = 17'd80354;
            17: half_period = 17'd85131;
            18: half_period = 17'd90192;
            19: half_period = 17'd0;
            20: half_period = 17'd90192;
            21: half_period = 17'd85131;
            22: half_period = 17'd90192;
            23: half_period = 17'd0;
            24: half_period = 17'd90192;
            25: half_period = 17'd80354;
            26: half_period = 17'd67568;
            27: half_period = 17'd60196;
            28: half_period = 17'd80354;
            29: half_period = 17'd67568;
            30: half_period = 17'd90192;
            31: half_period = 17'd0;
            default: half_period = 17'd0;
        endcase
    end
    always @(posedge CLK100MHZ) begin
        if (!CPU_RESETN) begin
            pwm_count <= 0;
            step_count <= 0;
            step <= 0;
            phase_count <= 0;
            phase_high <= 0;
        end else begin
            pwm_count <= pwm_count + 1'b1;
            if (step_count == 24'd9999999) begin // 100 ms per step
                step_count <= 0;
                step <= (step == 6'd31) ? 6'd0 : step + 1'b1;
                phase_count <= 0;
                phase_high <= 0;
            end else begin
                step_count <= step_count + 1'b1;
                if (half_period == 0) begin
                    phase_count <= 0;
                    phase_high <= 0;
                end else if (phase_count == half_period - 1'b1) begin
                    phase_count <= 0;
                    phase_high <= ~phase_high;
                end else phase_count <= phase_count + 1'b1;
            end
        end
    end
    // Brief 50% duty between notes to separate the melody without DC pops.
    wire quiet = half_period == 0 || step_count >= 24'd8750000;
    wire [7:0] duty = quiet ? 8'd128 : (phase_high ? 8'd192 : 8'd64);
    wire pwm_high = pwm_count < duty;
    wire enabled = CPU_RESETN && SW0;
    assign AUD_SD = enabled;
    assign LED0 = enabled;
    OBUFT pwm_output (.I(1'b0), .T(~(enabled && pwm_high)), .O(AUD_PWM));
endmodule
