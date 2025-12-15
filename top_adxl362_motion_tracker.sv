// Nexys-4 DDR ADXL362 Motion/Tilt Tracker
// - Reads ADXL362 over on-board SPI (ACL_* pins)
// - Displays tilt code on 7-seg (0/1/2/3) and optionally streams raw accel over UART (115200 8N1)
//
// Ports are matched to Digilent Nexys-4 DDR master XDC naming.

module top_adxl362_motion_tracker (
    input  logic        CLK100MHZ,
    input  logic        BTNC,          // reset button (active high)
    input  logic [15:0] SW,            // use SW[0] to enable UART streaming

    // 7-seg
    output logic        CA, CB, CC, CD, CE, CF, CG,
    output logic        DP,
    output logic [7:0]  AN,

    // ADXL362 (on-board "ACL" SPI)
    input  logic        ACL_MISO,
    output logic        ACL_MOSI,
    output logic        ACL_SCLK,
    output logic        ACL_CSN,

    // USB-UART (FTDI) pins (from master XDC)
    output logic        UART_TXD_IN,    // FPGA -> PC (TX)
    input  logic        UART_RXD_OUT    // PC -> FPGA (RX)  (unused)
);

    logic rst;
    assign rst = BTNC;

    // ====== ADXL362 interface ======
    logic signed [15:0] ax, ay, az;
    logic               sample_valid;

    adxl362_reader #(
        .CLK_HZ(100_000_000),
        .SPI_HZ(1_000_000),
        .SAMPLE_HZ(100)
    ) u_adxl (
        .clk(CLK100MHZ),
        .rst(rst),
        .miso(ACL_MISO),
        .mosi(ACL_MOSI),
        .sclk(ACL_SCLK),
        .csn(ACL_CSN),
        .ax(ax),
        .ay(ay),
        .az(az),
        .sample_valid(sample_valid)
    );

    // ====== Tilt estimation (very simple) ======
    // Use X/Y dominance to classify orientation:
    // 0: "up"    (Y positive dominant)
    // 1: "right" (X positive dominant)
    // 2: "down"  (Y negative dominant)
    // 3: "left"  (X negative dominant)
    logic [3:0] tilt_code;

    function automatic logic [15:0] abs16(input logic signed [15:0] v);
        abs16 = v[15] ? logic'( -v ) : logic'( v );
    endfunction

    always_comb begin
        logic [15:0] ax_abs, ay_abs;
        ax_abs = abs16(ax);
        ay_abs = abs16(ay);

        if (ay_abs >= ax_abs) begin
            tilt_code = (ay[15] == 1'b0) ? 4'd0 : 4'd2; // +Y : -Y
        end else begin
            tilt_code = (ax[15] == 1'b0) ? 4'd1 : 4'd3; // +X : -X
        end
    end

    // ====== 7-seg display ======
    // Show: [D3 D2 D1 D0] = 0 0 0 tilt_code
    logic [31:0] hex32;
    assign hex32 = {28'h0000000, tilt_code};

    sevenseg_hex8 u_7seg (
        .clk(CLK100MHZ),
        .rst(rst),
        .hex(hex32),
        .dp_mask(8'hFF),         // DP off on all digits (active-low DP handled inside)
        .an(AN),
        .ca(CA), .cb(CB), .cc(CC), .cd(CD), .ce(CE), .cf(CF), .cg(CG),
        .dp(DP)
    );

    // ====== UART streaming ======
    // When SW[0]=1, transmit "X=#### Y=#### Z=####\r\n" (hex) whenever a new sample arrives,
    // but throttled to about 10 Hz for readability.
    logic        uart_send;
    logic [7:0]  uart_data;
    logic        uart_busy;
    logic        uart_ready;

    uart_tx #(
        .CLK_HZ(100_000_000),
        .BAUD(115200)
    ) u_uart (
        .clk(CLK100MHZ),
        .rst(rst),
        .tx_start(uart_send),
        .tx_data(uart_data),
        .tx(UART_TXD_IN),
        .busy(uart_busy)
    );

    assign uart_ready = ~uart_busy;

    // Throttle counter for ~10 Hz
    logic [31:0] throttle_cnt;
    logic        allow_line;

    always_ff @(posedge CLK100MHZ) begin
        if (rst) begin
            throttle_cnt <= 32'd0;
            allow_line   <= 1'b0;
        end else begin
            allow_line <= 1'b0;
            if (throttle_cnt >= (100_000_000/10 - 1)) begin
                throttle_cnt <= 32'd0;
                allow_line   <= 1'b1;
            end else begin
                throttle_cnt <= throttle_cnt + 1;
            end
        end
    end

    // Line builder FSM
    // NOTE: We have >16 states in this UART line-builder FSM, so the enum
    // must be wider than 4 bits. Use 6 bits for plenty of headroom.
    typedef enum logic [5:0] {
        IDLE,
        S_X, S_EQ1, S_AX3, S_AX2, S_AX1, S_AX0, S_SP1,
        S_Y, S_EQ2, S_AY3, S_AY2, S_AY1, S_AY0, S_SP2,
        S_Z, S_EQ3, S_AZ3, S_AZ2, S_AZ1, S_AZ0, S_CR, S_LF
    } tx_state_t;

    tx_state_t st;

    function automatic [7:0] hexchar(input logic [3:0] nib);
        if (nib < 4'd10) hexchar = 8'd48 + nib;        // '0'..'9'
        else             hexchar = 8'd65 + (nib-10);   // 'A'..'F'
    endfunction

    always_ff @(posedge CLK100MHZ) begin
        if (rst) begin
            st        <= IDLE;
            uart_send <= 1'b0;
            uart_data <= 8'h00;
        end else begin
            uart_send <= 1'b0;

            if (SW[0] == 1'b0) begin
                st <= IDLE;
            end else begin
                case (st)
                    IDLE: begin
                        if (sample_valid && allow_line) begin
                            st <= S_X;
                        end
                    end

                    // helper task-like pattern: only advance when UART is ready
                    S_X:    if (uart_ready) begin uart_data<= "X"; uart_send<=1'b1; st<=S_EQ1; end
                    S_EQ1:  if (uart_ready) begin uart_data<= "="; uart_send<=1'b1; st<=S_AX3; end
                    S_AX3:  if (uart_ready) begin uart_data<= hexchar(ax[15:12]); uart_send<=1'b1; st<=S_AX2; end
                    S_AX2:  if (uart_ready) begin uart_data<= hexchar(ax[11:8]);  uart_send<=1'b1; st<=S_AX1; end
                    S_AX1:  if (uart_ready) begin uart_data<= hexchar(ax[7:4]);   uart_send<=1'b1; st<=S_AX0; end
                    S_AX0:  if (uart_ready) begin uart_data<= hexchar(ax[3:0]);   uart_send<=1'b1; st<=S_SP1; end
                    S_SP1:  if (uart_ready) begin uart_data<= " "; uart_send<=1'b1; st<=S_Y; end

                    S_Y:    if (uart_ready) begin uart_data<= "Y"; uart_send<=1'b1; st<=S_EQ2; end
                    S_EQ2:  if (uart_ready) begin uart_data<= "="; uart_send<=1'b1; st<=S_AY3; end
                    S_AY3:  if (uart_ready) begin uart_data<= hexchar(ay[15:12]); uart_send<=1'b1; st<=S_AY2; end
                    S_AY2:  if (uart_ready) begin uart_data<= hexchar(ay[11:8]);  uart_send<=1'b1; st<=S_AY1; end
                    S_AY1:  if (uart_ready) begin uart_data<= hexchar(ay[7:4]);   uart_send<=1'b1; st<=S_AY0; end
                    S_AY0:  if (uart_ready) begin uart_data<= hexchar(ay[3:0]);   uart_send<=1'b1; st<=S_SP2; end
                    S_SP2:  if (uart_ready) begin uart_data<= " "; uart_send<=1'b1; st<=S_Z; end

                    S_Z:    if (uart_ready) begin uart_data<= "Z"; uart_send<=1'b1; st<=S_EQ3; end
                    S_EQ3:  if (uart_ready) begin uart_data<= "="; uart_send<=1'b1; st<=S_AZ3; end
                    S_AZ3:  if (uart_ready) begin uart_data<= hexchar(az[15:12]); uart_send<=1'b1; st<=S_AZ2; end
                    S_AZ2:  if (uart_ready) begin uart_data<= hexchar(az[11:8]);  uart_send<=1'b1; st<=S_AZ1; end
                    S_AZ1:  if (uart_ready) begin uart_data<= hexchar(az[7:4]);   uart_send<=1'b1; st<=S_AZ0; end
                    S_AZ0:  if (uart_ready) begin uart_data<= hexchar(az[3:0]);   uart_send<=1'b1; st<=S_CR; end

                    S_CR:   if (uart_ready) begin uart_data<= 8'h0D; uart_send<=1'b1; st<=S_LF; end
                    S_LF:   if (uart_ready) begin uart_data<= 8'h0A; uart_send<=1'b1; st<=IDLE; end

                    default: st <= IDLE;
                endcase
            end
        end
    end

endmodule
