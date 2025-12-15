// Simple SPI master for byte transfers, mode 0 (CPOL=0, CPHA=0)
// Drives SCLK at ~SPI_HZ and shifts MSB-first.
// Transaction is controlled externally by asserting start with a byte to transmit.
// Returns received byte and done pulse after 8 bits.

module spi_byte_master #(
    parameter int CLK_HZ = 100_000_000,
    parameter int SPI_HZ = 1_000_000
) (
    input  logic clk,
    input  logic rst,

    input  logic start,
    input  logic [7:0] tx_byte,
    output logic [7:0] rx_byte,
    output logic busy,
    output logic done,

    // SPI pins
    input  logic miso,
    output logic mosi,
    output logic sclk
);

    localparam int DIV = (CLK_HZ/(2*SPI_HZ)); // half-period divider
    localparam int DIVW = (DIV <= 1) ? 1 : $clog2(DIV);

    logic [DIVW-1:0] div_cnt;
    logic            sclk_i;

    logic [2:0] bit_idx;
    logic [7:0] shifter_tx;
    logic [7:0] shifter_rx;

    assign sclk = sclk_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            busy      <= 1'b0;
            done      <= 1'b0;
            div_cnt   <= '0;
            sclk_i    <= 1'b0;
            bit_idx   <= 3'd0;
            shifter_tx<= 8'h00;
            shifter_rx<= 8'h00;
            mosi      <= 1'b0;
            rx_byte   <= 8'h00;
        end else begin
            done <= 1'b0;

            if (!busy) begin
                sclk_i  <= 1'b0;
                div_cnt <= '0;
                if (start) begin
                    busy       <= 1'b1;
                    bit_idx    <= 3'd7;
                    shifter_tx <= tx_byte;
                    shifter_rx <= 8'h00;
                    mosi       <= tx_byte[7]; // present first bit before first rising edge
                end
            end else begin
                // clock divider
                if (DIV == 1) begin
                    // toggle every cycle
                    sclk_i <= ~sclk_i;
                end else begin
                    if (div_cnt == DIV-1) begin
                        div_cnt <= '0;
                        sclk_i  <= ~sclk_i;
                    end else begin
                        div_cnt <= div_cnt + 1;
                    end
                end

                // On rising edge: sample MISO
                if ((DIV == 1 && sclk_i == 1'b0) || (DIV != 1 && div_cnt == DIV-1 && sclk_i == 1'b0)) begin
                    shifter_rx[bit_idx] <= miso;
                    if (bit_idx == 0) begin
                        // will complete on next falling edge
                    end
                end

                // On falling edge: advance bit / drive MOSI next
                if ((DIV == 1 && sclk_i == 1'b1) || (DIV != 1 && div_cnt == DIV-1 && sclk_i == 1'b1)) begin
                    if (bit_idx == 0) begin
                        busy    <= 1'b0;
                        done    <= 1'b1;
                        rx_byte <= shifter_rx;
                        mosi    <= 1'b0;
                    end else begin
                        bit_idx <= bit_idx - 1;
                        mosi    <= shifter_tx[bit_idx-1];
                    end
                end
            end
        end
    end

endmodule
