module fixed_point_sqrt_q8_8 # (
    parameter int STAGES = 12,
    parameter int FRAC_OUT = 8
)
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        in_valid,
    input  logic [23:0] radicand,
    input  logic [3:0]  tag_in,
    output logic [15:0] root,
    output logic        out_valid,
    output logic [3:0]  tag_out
);

    localparam int RAD_W = 2 * STAGES;
    localparam int EXTRA_FRAC = FRAC_OUT - 8;
    localparam int USED_BITS = RAD_W - 2 * EXTRA_FRAC;

    // Zero-pad clamped radicand to RAD_W bits so sqrt yields STAGES-bit Q(STAGES-8).8 root
    logic [RAD_W-1:0] radicand_ext;

    generate
        if (USED_BITS < 24) begin : gen_clamp
            assign radicand_ext = (|radicand[23:USED_BITS]) ? {RAD_W{1'b1}} : (EXTRA_FRAC > 0) ? {radicand[USED_BITS-1:0], {2*EXTRA_FRAC{1'b0}}} : radicand[USED_BITS-1:0];
        end else begin : gen_full
            assign radicand_ext = radicand;
        end
    endgenerate

    // Pipeline registers for stages 0 through 11 (12 stages total)
    logic               valid_pipe [0:STAGES-1];
    logic signed [25:0] rem_pipe   [0:STAGES-1]; // 26-bit signed remainder
    logic [RAD_W-1:0]   x_pipe     [0:STAGES-1];
    logic [STAGES-1:0]  q_pipe     [0:STAGES-1]; // 12-bit Q4.8 internal root
    logic [3:0]         tag_pipe   [0:STAGES-1];

    // Combinational next-stage signals
    logic signed [25:0] rem_shifted [0:STAGES-1];
    logic signed [25:0] test_val    [0:STAGES-1];
    logic signed [25:0] rem_next    [0:STAGES-1];
    logic [STAGES-1:0]  q_next      [0:STAGES-1];

    always_comb begin
        // Stage 0: Initial step
        rem_shifted[0] = $signed({24'd0, radicand_ext[RAD_W-1:RAD_W-2]});
        test_val[0]    = 26'sd1; // {12'd0, 12'd0, 2'b01}
        rem_next[0]    = rem_shifted[0] - test_val[0];
        q_next[0]      = {{(STAGES-1){1'b0}}, ~rem_next[0][25]};

        // Stages 1 to 11: Iterative non-restoring steps
        for (int i = 1; i < STAGES; i++) begin
            rem_shifted[i] = $signed({rem_pipe[i-1][23:0], x_pipe[i-1][RAD_W-1:RAD_W-2]});

            // Check sign bit [25] of previous remainder
            if (rem_pipe[i-1][25]) begin
                test_val[i] = signed'({(26-STAGES-2)'(0), q_pipe[i-1], 2'b11});
                rem_next[i] = rem_shifted[i] + test_val[i];
            end else begin
                test_val[i] = signed'({(26-STAGES-2)'(0), q_pipe[i-1], 2'b01});
                rem_next[i] = rem_shifted[i] - test_val[i];
            end

            q_next[i] = {q_pipe[i-1][STAGES-2:0], ~rem_next[i][25]};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < STAGES; i++) begin
                valid_pipe[i] <= 1'b0;
                tag_pipe[i]   <= 4'b0;
                rem_pipe[i]   <= 26'sd0;
                x_pipe[i]     <= '0;
                q_pipe[i]     <= '0;
            end
        end else begin
            // Stage 0 register update
            valid_pipe[0] <= in_valid;
            tag_pipe[0]   <= tag_in;
            rem_pipe[0]   <= rem_next[0];
            x_pipe[0]     <= {radicand_ext[RAD_W-3:0], 2'b00};
            q_pipe[0]     <= q_next[0];

            // Stages 1 to STAGES-1 register updates
            for (int i = 1; i < STAGES; i++) begin
                valid_pipe[i] <= valid_pipe[i-1];
                tag_pipe[i]   <= tag_pipe[i-1];
                rem_pipe[i]   <= rem_next[i];
                x_pipe[i]     <= {x_pipe[i-1][RAD_W-3:0], 2'b00};
                q_pipe[i]     <= q_next[i];
            end
        end
    end

    // Zero-extend 12-bit Q4.8 result to 16-bit Q8.8 output
    assign root      = {{(16 - STAGES){1'b0}}, q_pipe[STAGES-1]};
    assign out_valid = valid_pipe[STAGES-1];
    assign tag_out   = tag_pipe[STAGES-1];

endmodule
