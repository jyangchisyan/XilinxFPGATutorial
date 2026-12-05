module nyan_vga (
    input wire CLK100MHZ,
    input wire CPU_RESETN,
    output wire [3:0] VGA_R,
    output wire [3:0] VGA_G,
    output wire [3:0] VGA_B,
    output wire VGA_HS,
    output wire VGA_VS
);
    // 640x480 at about 59.5 Hz from the board's 100 MHz clock.
    reg [1:0] pixel_div = 0;
    reg [9:0] h = 0;
    reg [9:0] v = 0;
    reg [3:0] frame = 0;
    always @(posedge CLK100MHZ) begin
        if (!CPU_RESETN) begin
            pixel_div <= 0;
            h <= 0;
            v <= 0;
            frame <= 0;
        end else begin
            pixel_div <= pixel_div + 1'b1;
            if (pixel_div == 2'd3) begin
                if (h == 10'd799) begin
                    h <= 0;
                    if (v == 10'd524) begin
                        v <= 0;
                        frame <= frame + 1'b1;
                    end else v <= v + 1'b1;
                end else h <= h + 1'b1;
            end
        end
    end
    assign VGA_HS = !(h >= 10'd656 && h < 10'd752);
    assign VGA_VS = !(v >= 10'd490 && v < 10'd492);

    // Colors are 4 bits per channel in the Nexys A7 VGA resistor DAC.
    localparam [11:0] SPACE=12'h113, STAR=12'hFFD, OUTLINE=12'h212,
        FUR=12'hBBB, FUR_LIGHT=12'hDDD, CRUST=12'hB76,
        PASTRY=12'hFAD, SPRINKLE=12'hF45, CHEEK=12'hF9B,
        RED=12'hF44, ORANGE=12'hF84, YELLOW=12'hFF4,
        GREEN=12'h4D6, BLUE=12'h49F, PURPLE=12'hA5D;
    wire [9:0] y = v - (frame[3] ? 10'd4 : 10'd0);
    wire star = ((h >= 50 && h < 66 && v >= 72 && v < 76) ||
                 (h >= 56 && h < 60 && v >= 66 && v < 82) ||
                 (h >= 540 && h < 556 && v >= 86 && v < 90) ||
                 (h >= 546 && h < 550 && v >= 80 && v < 96) ||
                 (h >= 120 && h < 136 && v >= 378 && v < 382) ||
                 (h >= 126 && h < 130 && v >= 372 && v < 388) ||
                 (h >= 568 && h < 584 && v >= 354 && v < 358) ||
                 (h >= 574 && h < 578 && v >= 348 && v < 364));
    reg [11:0] rgb;
    always @* begin
        rgb = SPACE;
        if (star) rgb = STAR;

        // Six trailing rainbow bands, 12 pixels high, with a stepped tail.
        if (h < 270 && y >= 222 && y < 294) begin
            if (y < 234) rgb = RED;
            else if (y < 246) rgb = ORANGE;
            else if (y < 258) rgb = YELLOW;
            else if (y < 270) rgb = GREEN;
            else if (y < 282) rgb = BLUE;
            else rgb = PURPLE;
        end
        if (h < 256 && h[5] && y >= 222 && y < 226) rgb = SPACE;

        // Tail and paws sit behind the pastry and face.
        if (h >= 234 && h < 278 && y >= 256 && y < 280) rgb = OUTLINE;
        if (h >= 240 && h < 278 && y >= 262 && y < 274) rgb = FUR;
        if (h >= 282 && h < 316 && y >= 292 && y < 324) rgb = OUTLINE;
        if (h >= 288 && h < 310 && y >= 296 && y < 318) rgb = FUR;
        if (h >= 346 && h < 378 && y >= 292 && y < 324) rgb = OUTLINE;
        if (h >= 352 && h < 372 && y >= 296 && y < 318) rgb = FUR;
        if (h >= 406 && h < 436 && y >= 288 && y < 320) rgb = OUTLINE;
        if (h >= 412 && h < 430 && y >= 292 && y < 314) rgb = FUR;
        if (h >= 458 && h < 486 && y >= 288 && y < 320) rgb = OUTLINE;
        if (h >= 464 && h < 480 && y >= 292 && y < 314) rgb = FUR;

        // Pop-tart body: dark border, crust, icing, then sprinkles.
        if (h >= 260 && h < 402 && y >= 190 && y < 310) rgb = OUTLINE;
        if (h >= 268 && h < 394 && y >= 198 && y < 302) rgb = CRUST;
        if (h >= 278 && h < 384 && y >= 208 && y < 292) rgb = PASTRY;
        if ((h >= 294 && h < 302 && y >= 222 && y < 228) ||
            (h >= 336 && h < 344 && y >= 216 && y < 222) ||
            (h >= 360 && h < 368 && y >= 252 && y < 258) ||
            (h >= 306 && h < 314 && y >= 270 && y < 276) ||
            (h >= 330 && h < 338 && y >= 244 && y < 250)) rgb = SPRINKLE;

        // Ears and face with square pixel-art features.
        if (h >= 382 && h < 410 && y >= 202 && y < 244) rgb = OUTLINE;
        if (h >= 388 && h < 404 && y >= 210 && y < 238) rgb = FUR;
        if (h >= 454 && h < 482 && y >= 202 && y < 244) rgb = OUTLINE;
        if (h >= 460 && h < 476 && y >= 210 && y < 238) rgb = FUR;
        if (h >= 370 && h < 494 && y >= 226 && y < 304) rgb = OUTLINE;
        if (h >= 378 && h < 486 && y >= 234 && y < 296) rgb = FUR;
        if (h >= 386 && h < 478 && y >= 240 && y < 288) rgb = FUR_LIGHT;
        if ((h >= 396 && h < 410 && y >= 250 && y < 266) ||
            (h >= 452 && h < 466 && y >= 250 && y < 266)) rgb = OUTLINE;
        if ((h >= 388 && h < 402 && y >= 270 && y < 280) ||
            (h >= 462 && h < 476 && y >= 270 && y < 280)) rgb = CHEEK;
        if (h >= 426 && h < 436 && y >= 270 && y < 278) rgb = OUTLINE;
        if ((h >= 416 && h < 426 && y >= 278 && y < 284) ||
            (h >= 436 && h < 446 && y >= 278 && y < 284)) rgb = OUTLINE;
    end
    wire active = h < 10'd640 && v < 10'd480;
    assign VGA_R = active ? rgb[11:8] : 4'd0;
    assign VGA_G = active ? rgb[7:4] : 4'd0;
    assign VGA_B = active ? rgb[3:0] : 4'd0;
endmodule
