// 8-digit seven-seg hex display driver for Nexys-4 DDR (active-low segments/anodes)
// Inputs:
//  - hex[31:0] : 8 nibbles, displayed on AN[7:0] (AN[0] = least-significant digit)
//  - dp_mask[7:0] : 1=DP off, 0=DP on (DP is active-low on board)
//
// Outputs are individual segment pins CA..CG and DP, plus AN[7:0].

module sevenseg_hex8 (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] hex,
    input  logic [7:0]  dp_mask,
    output logic [7:0]  an,
    output logic        ca, cb, cc, cd, ce, cf, cg,
    output logic        dp
);

    // refresh ~1kHz per digit (8kHz scan)
    localparam int REFRESH_DIV = 100_000_000 / 8000;
    localparam int RW = (REFRESH_DIV <= 1) ? 1 : $clog2(REFRESH_DIV);

    logic [RW-1:0] rcnt;
    logic [2:0]    digit;

    always_ff @(posedge clk) begin
        if (rst) begin
            rcnt  <= '0;
            digit <= 3'd0;
        end else begin
            if (REFRESH_DIV <= 1) begin
                digit <= digit + 1;
            end else if (rcnt == REFRESH_DIV-1) begin
                rcnt  <= '0;
                digit <= digit + 1;
            end else begin
                rcnt <= rcnt + 1;
            end
        end
    end

    logic [3:0] nib;
    always_comb begin
        case (digit)
            3'd0: nib = hex[3:0];
            3'd1: nib = hex[7:4];
            3'd2: nib = hex[11:8];
            3'd3: nib = hex[15:12];
            3'd4: nib = hex[19:16];
            3'd5: nib = hex[23:20];
            3'd6: nib = hex[27:24];
            3'd7: nib = hex[31:28];
            default: nib = 4'h0;
        endcase
    end

    // active-low anodes: drive one low at a time
    always_comb begin
        an = 8'hFF;
        an[digit] = 1'b0;
    end

    // hex to 7-seg (active-low)
    logic [6:0] seg_n; // {a,b,c,d,e,f,g} active-low
    always_comb begin
        unique case (nib)
            4'h0: seg_n = 7'b0000001;
            4'h1: seg_n = 7'b1001111;
            4'h2: seg_n = 7'b0010010;
            4'h3: seg_n = 7'b0000110;
            4'h4: seg_n = 7'b1001100;
            4'h5: seg_n = 7'b0100100;
            4'h6: seg_n = 7'b0100000;
            4'h7: seg_n = 7'b0001111;
            4'h8: seg_n = 7'b0000000;
            4'h9: seg_n = 7'b0000100;
            4'hA: seg_n = 7'b0001000;
            4'hB: seg_n = 7'b1100000;
            4'hC: seg_n = 7'b0110001;
            4'hD: seg_n = 7'b1000010;
            4'hE: seg_n = 7'b0110000;
            4'hF: seg_n = 7'b0111000;
            default: seg_n = 7'b1111111;
        endcase
    end

    assign ca = seg_n[6];
    assign cb = seg_n[5];
    assign cc = seg_n[4];
    assign cd = seg_n[3];
    assign ce = seg_n[2];
    assign cf = seg_n[1];
    assign cg = seg_n[0];

    // DP active-low
    assign dp = dp_mask[digit] ? 1'b1 : 1'b0;

endmodule
