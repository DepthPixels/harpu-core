`timescale 1ns / 1ps

module vec3_normalize(
    input  logic               clk,
    input  logic               reset,
    input  logic signed [15:0] nx_in,
    input  logic signed [15:0] ny_in,
    input  logic signed [15:0] nz_in,
    input  logic        [3:0]  tag_in,
    input  logic               valid,

    output logic signed [15:0] norm_x,
    output logic signed [15:0] norm_y,
    output logic signed [15:0] norm_z,
    output logic        [3:0]  tag_out,
    output logic               out_valid
);

    // Pipeline regs (6-cycle total latency, well within 16-cycle S_NORM_WAIT)
    logic signed [15:0] nx_pipe [5];
    logic signed [15:0] ny_pipe [5];
    logic signed [15:0] nz_pipe [5];
    logic        [3:0]  tag_pipe [5];
    logic               valid_pipe [5];

    logic signed [31:0] sq_x, sq_y, sq_z;
    logic        [31:0] S;

    // Stage 1A (Parallel Un-Cascaded DSP Squares) & Stage 1B (3-Term Sum)
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            for (int i = 0; i < 5; i++) begin
                nx_pipe[i]    <= 16'sd0;
                ny_pipe[i]    <= 16'sd0;
                nz_pipe[i]    <= 16'sd0;
                tag_pipe[i]   <= 4'd0;
                valid_pipe[i] <= 1'b0;
            end
            sq_x <= 32'sd0;
            sq_y <= 32'sd0;
            sq_z <= 32'sd0;
            S    <= 32'd0;
        end
        else begin
            sq_x <= 32'($signed(nx_pipe[0])) * 32'($signed(nx_pipe[0]));
            sq_y <= 32'($signed(ny_pipe[0])) * 32'($signed(ny_pipe[0]));
            sq_z <= 32'($signed(nz_pipe[0])) * 32'($signed(nz_pipe[0]));

            if (valid_pipe[1]) begin
                S <= $unsigned(sq_x + sq_y + sq_z);
            end else begin
                S <= 32'd0;
            end

            nx_pipe[0]    <= nx_in;
            ny_pipe[0]    <= ny_in;
            nz_pipe[0]    <= nz_in;
            tag_pipe[0]   <= tag_in;
            valid_pipe[0] <= valid;

            for (int i = 1; i < 5; i++) begin
                nx_pipe[i]    <= nx_pipe[i-1];
                ny_pipe[i]    <= ny_pipe[i-1];
                nz_pipe[i]    <= nz_pipe[i-1];
                tag_pipe[i]   <= tag_pipe[i-1];
                valid_pipe[i] <= valid_pipe[i-1];
            end
        end
    end

    // Stage 2 -> Find Shift and use inverse Square Root
    logic [4:0] msb;
    logic [3:0] even_shift_comb;
    logic [3:0] s2_even_shift;
    logic [7:0] m; // Intermediate in Q2.6
    logic [15:0] inv_m_comb; // Q0.16 inverse sqrt
    logic [15:0] s2_inv_m; // Q0.16 inverse sqrt
    logic bypass; // Bypass for zero vector

    lut_inv_sqrt_vec3 u_inv_sqrt_vec3 (
        .addr(m),
        .dout(inv_m_comb)
    );

    always_comb begin
        msb = 5'b0;
        for (int unsigned i = 0; i < 32; i++) begin
            if (S[i] == 1'b1) begin
                msb = 5'(i);
            end
        end
        even_shift_comb = msb[4:1];
        if (even_shift_comb >= 4'd3) begin
            m = 8'(S >> ({even_shift_comb, 1'b0} - 6));
        end else begin
            m = 8'(S << (6 - {even_shift_comb, 1'b0}));
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            bypass <= 1'b0;
            s2_even_shift <= 4'b0;
            s2_inv_m <= 16'b0;
        end
        else begin
            s2_even_shift <= even_shift_comb;
            s2_inv_m <= inv_m_comb;
            bypass <= (S == 32'b0);
        end
    end

    // Stage 3A (DSP Multiply) -> Stage 3B (Barrel Shift)
    logic signed [31:0] prod_x, prod_y, prod_z;
    logic        [3:0]  s3_even_shift;
    logic               s3_bypass;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            prod_x        <= 32'sd0;
            prod_y        <= 32'sd0;
            prod_z        <= 32'sd0;
            s3_even_shift <= 4'd0;
            s3_bypass     <= 1'b0;
            norm_x        <= 16'sd0;
            norm_y        <= 16'sd0;
            norm_z        <= 16'sd0;
            tag_out       <= 4'd0;
            out_valid     <= 1'b0;
        end
        else begin
            // Stage 3A: Multiply only (DSP48E1)
            prod_x        <= 32'($signed(nx_pipe[3])) * $signed({16'b0, s2_inv_m});
            prod_y        <= 32'($signed(ny_pipe[3])) * $signed({16'b0, s2_inv_m});
            prod_z        <= 32'($signed(nz_pipe[3])) * $signed({16'b0, s2_inv_m});
            s3_even_shift <= s2_even_shift;
            s3_bypass     <= bypass;

            // Stage 3B: Variable barrel shift only
            norm_x    <= (valid_pipe[4] && !s3_bypass) ? 16'(prod_x >>> (s3_even_shift + 8)) : 16'sh0000;
            norm_y    <= (valid_pipe[4] && !s3_bypass) ? 16'(prod_y >>> (s3_even_shift + 8)) : 16'sh0000;
            norm_z    <= (valid_pipe[4]) ? (s3_bypass ? -16'sd256 : 16'(prod_z >>> (s3_even_shift + 8))) : 16'sh0000;
            tag_out   <= tag_pipe[4];
            out_valid <= valid_pipe[4];
        end
    end
endmodule
