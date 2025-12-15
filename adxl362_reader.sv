module adxl362_reader #(
    parameter int CLK_HZ    = 100_000_000,
    parameter int SPI_HZ    = 1_000_000,
    parameter int SAMPLE_HZ = 100
)(
    input  logic clk,
    input  logic rst,

    input  logic miso,
    output logic mosi,
    output logic sclk,
    output logic csn,

    output logic signed [15:0] ax,
    output logic signed [15:0] ay,
    output logic signed [15:0] az,
    output logic sample_valid
);

    // ========= SPI byte engine =========
    logic        spi_start;
    logic [7:0]  spi_tx;
    logic [7:0]  spi_rx;
    logic        spi_busy;
    logic        spi_done;

    spi_byte_master #(
        .CLK_HZ(CLK_HZ),
        .SPI_HZ(SPI_HZ)
    ) u_spi (
        .clk(clk),
        .rst(rst),
        .start(spi_start),
        .tx_byte(spi_tx),
        .rx_byte(spi_rx),
        .busy(spi_busy),
        .done(spi_done),
        .miso(miso),
        .mosi(mosi),
        .sclk(sclk)
    );

    // ========= sample tick =========
    localparam int SAMPLE_DIV = (SAMPLE_HZ <= 0) ? CLK_HZ : (CLK_HZ / SAMPLE_HZ);
    localparam int SDW = (SAMPLE_DIV <= 1) ? 1 : $clog2(SAMPLE_DIV);

    logic [SDW-1:0] sample_cnt;
    logic           sample_tick;

    always_ff @(posedge clk) begin
        if (rst) begin
            sample_cnt  <= '0;
            sample_tick <= 1'b0;
        end else begin
            sample_tick <= 1'b0;
            if (SAMPLE_DIV <= 1) begin
                sample_tick <= 1'b1;
            end else if (sample_cnt == SAMPLE_DIV-1) begin
                sample_cnt  <= '0;
                sample_tick <= 1'b1;
            end else begin
                sample_cnt <= sample_cnt + 1;
            end
        end
    end

    // ========= ADXL362 protocol =========
    // Init:
    //   (power-up) CS high wait
    //   soft reset: write 0x52 to 0x1F  -> 0x0A, 0x1F, 0x52
    //   measure:   write 0x02 to 0x2D  -> 0x0A, 0x2D, 0x02
    // Read burst:
    //   0x0B, 0x0E, then 6 dummy bytes to read X/Y/Z

    typedef enum logic [3:0] {ST_PUP, ST_RST, ST_WAIT1, ST_MEAS, ST_WAIT2, ST_IDLE, ST_XFER, ST_DONE} st_t;
    st_t st;

    // wait counters
    localparam int WAIT_MS   = 10;
    localparam int WAIT_CYC  = (CLK_HZ/1000)*WAIT_MS;
    localparam int WCW       = (WAIT_CYC<=1)?1:$clog2(WAIT_CYC);
    logic [WCW-1:0] wait_cnt;

    // initial power-up wait (hold CS high longer)
    localparam int PUP_MS   = 25;
    localparam int PUP_CYC  = (CLK_HZ/1000)*PUP_MS;
    localparam int PCW      = (PUP_CYC<=1)?1:$clog2(PUP_CYC);
    logic [PCW-1:0] pup_cnt;

    logic [3:0]  nbytes;
    logic [3:0]  idx;
    logic [7:0]  tx_buf [0:15];
    logic [7:0]  rx_buf [0:15];

    // Launch one SPI byte
    task automatic launch_byte(input logic [7:0] b);
        begin
            spi_tx    = b;
            spi_start = 1'b1;
        end
    endtask

    integer k;

    always_ff @(posedge clk) begin
        if (rst) begin
            st           <= ST_PUP;
            csn          <= 1'b1;
            spi_start    <= 1'b0;
            spi_tx       <= 8'h00;
            nbytes       <= 4'd0;
            idx          <= 4'd0;
            ax           <= 16'sd0;
            ay           <= 16'sd0;
            az           <= 16'sd0;
            sample_valid <= 1'b0;
            wait_cnt     <= '0;
            pup_cnt      <= '0;
            for (k=0; k<16; k=k+1) begin
                tx_buf[k] <= 8'h00;
                rx_buf[k] <= 8'h00;
            end
        end else begin
            spi_start    <= 1'b0;
            sample_valid <= 1'b0;

            case (st)

                // -------- power-up: hold CS high before first SPI --------
                ST_PUP: begin
                    csn <= 1'b1;
                    if (pup_cnt == PUP_CYC-1) begin
                        pup_cnt <= '0;
                        st <= ST_RST;
                    end else begin
                        pup_cnt <= pup_cnt + 1;
                    end
                end

                // -------- init: soft reset --------
                ST_RST: begin
                    // ADXL362 soft reset: write 0x52 to 0x1F
                    tx_buf[0] <= 8'h0A; // WRITE
                    tx_buf[1] <= 8'h1F; // SOFT_RESET
                    tx_buf[2] <= 8'h52; // magic
                    nbytes    <= 4'd3;
                    idx       <= 4'd0;
                    csn       <= 1'b0;
                    st        <= ST_XFER;
                end

                // -------- wait after reset --------
                ST_WAIT1: begin
                    csn <= 1'b1;
                    if (wait_cnt == WAIT_CYC-1) begin
                        wait_cnt <= '0;
                        st <= ST_MEAS;
                    end else begin
                        wait_cnt <= wait_cnt + 1;
                    end
                end

                // -------- init: enable measurement mode --------
                ST_MEAS: begin
                    // POWER_CTL (0x2D) = 0x02 (MEASURE)
                    tx_buf[0] <= 8'h0A; // WRITE
                    tx_buf[1] <= 8'h2D; // POWER_CTL
                    tx_buf[2] <= 8'h02; // MEASURE
                    nbytes    <= 4'd3;
                    idx       <= 4'd0;
                    csn       <= 1'b0;
                    st        <= ST_XFER;
                end

                // -------- wait after enabling measure --------
                ST_WAIT2: begin
                    csn <= 1'b1;
                    if (wait_cnt == WAIT_CYC-1) begin
                        wait_cnt <= '0;
                        st <= ST_IDLE;
                    end else begin
                        wait_cnt <= wait_cnt + 1;
                    end
                end

                // -------- idle until next sample tick --------
                ST_IDLE: begin
                    csn <= 1'b1;
                    if (sample_tick) begin
                        // prepare read burst
                        tx_buf[0] <= 8'h0B; // READ
                        tx_buf[1] <= 8'h0E; // XDATA_L
                        tx_buf[2] <= 8'h00; // dummy
                        tx_buf[3] <= 8'h00;
                        tx_buf[4] <= 8'h00;
                        tx_buf[5] <= 8'h00;
                        tx_buf[6] <= 8'h00;
                        tx_buf[7] <= 8'h00;
                        nbytes    <= 4'd8;  // 2 header + 6 data bytes
                        idx       <= 4'd0;
                        csn       <= 1'b0;
                        st        <= ST_XFER;
                    end
                end

                // -------- shift out tx_buf[idx], store rx into rx_buf[idx] --------
                ST_XFER: begin
                    if (!spi_busy && !spi_start) begin
                        launch_byte(tx_buf[idx]);
                    end

                    if (spi_done) begin
                        rx_buf[idx] <= spi_rx;

                        if (idx == nbytes-1) begin
                            st <= ST_DONE;
                        end else begin
                            idx <= idx + 1;
                        end
                    end
                end

                // -------- transaction complete --------
                ST_DONE: begin
                    csn <= 1'b1;

                    // If this was a read burst (nbytes==8), parse rx_buf[2..7]
                    if (nbytes == 4'd8) begin
                        logic [7:0] xL, xH, yL, yH, zL, zH;
                        xL = rx_buf[2];
                        xH = rx_buf[3];
                        yL = rx_buf[4];
                        yH = rx_buf[5];
                        zL = rx_buf[6];
                        zH = rx_buf[7];

                        ax <= $signed({xH, xL});
                        ay <= $signed({yH, yL});
                        az <= $signed({zH, zL});
                        sample_valid <= 1'b1;
                    end

                    // decide next state based on what we just did
                    if (nbytes == 4'd3 && tx_buf[1] == 8'h1F) begin
                        st <= ST_WAIT1;
                    end else if (nbytes == 4'd3 && tx_buf[1] == 8'h2D) begin
                        st <= ST_WAIT2;
                    end else begin
                        st <= ST_IDLE;
                    end
                end

                default: st <= ST_IDLE;
            endcase
        end
    end

endmodule
