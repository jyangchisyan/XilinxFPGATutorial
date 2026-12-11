`timescale 1ns/1ps
module tb_blink_counter;
    reg clk = 0;
    reg rst = 1;
    wire led;
    integer cycle;
    integer expected;

    always #5 clk = ~clk;

    blink_counter #(.COUNT_MAX(3)) dut (
        .clk(clk), .rst(rst), .led(led)
    );

    initial begin
        repeat (2) @(negedge clk);
        if (led !== 1'b0)
            $fatal(1, "Reset did not clear LED");
        rst = 0;

        for (cycle = 1; cycle <= 12; cycle = cycle + 1) begin
            @(posedge clk);
            #1;
            expected = (cycle / 3) % 2;
            if (led !== expected[0])
                $fatal(1, "Wrong LED at cycle %0d", cycle);
        end

        // 先執行一個未完成的計數，再於運作中重置。
        @(posedge clk);
        #1;
        @(negedge clk);
        rst = 1;
        @(posedge clk);
        #1;
        if (led !== 1'b0 || dut.count !== 32'd0)
            $fatal(1, "Mid-run reset did not clear state");

        @(negedge clk);
        rst = 0;
        for (cycle = 1; cycle <= 3; cycle = cycle + 1) begin
            @(posedge clk);
            #1;
            expected = (cycle == 3);
            if (led !== expected[0])
                $fatal(1, "Wrong restart interval at cycle %0d", cycle);
        end

        $display("PASS: blink interval and mid-run reset");
        $finish;
    end

    initial begin
        #1000;
        $fatal(1, "Simulation timeout");
    end
endmodule
