// UART transmitter (8N1) for FPGA -> PC
module uart_tx #(
    parameter int CLK_HZ = 100_000_000,
    parameter int BAUD   = 115200
)(
    input  logic clk,
    input  logic rst,
    input  logic tx_start,
    input  logic [7:0] tx_data,
    output logic tx,
    output logic busy
);

    localparam int BAUD_DIV = CLK_HZ / BAUD;
    localparam int BW = (BAUD_DIV <= 1) ? 1 : $clog2(BAUD_DIV);

    logic [BW-1:0] baud_cnt;
    logic [3:0]    bit_idx;
    logic [9:0]    shifter;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx       <= 1'b1;
            busy     <= 1'b0;
            baud_cnt <= '0;
            bit_idx  <= 4'd0;
            shifter  <= 10'h3FF;
        end else begin
            if (!busy) begin
                tx <= 1'b1;
                if (tx_start) begin
                    // frame: start(0) + 8 data bits (LSB first) + stop(1)
                    shifter  <= {1'b1, tx_data, 1'b0};
                    busy     <= 1'b1;
                    bit_idx  <= 4'd0;
                    baud_cnt <= '0;
                    tx       <= 1'b0;
                end
            end else begin
                // advance at baud rate
                if (BAUD_DIV <= 1) begin
                    baud_cnt <= '0;
                end else if (baud_cnt == BAUD_DIV-1) begin
                    baud_cnt <= '0;
                end else begin
                    baud_cnt <= baud_cnt + 1;
                end

                if ((BAUD_DIV <= 1) || (baud_cnt == BAUD_DIV-1)) begin
                    if (bit_idx == 4'd9) begin
                        busy <= 1'b0;
                        tx   <= 1'b1;
                    end else begin
                        bit_idx <= bit_idx + 1;
                        tx      <= shifter[bit_idx+1];
                    end
                end
            end
        end
    end

endmodule
