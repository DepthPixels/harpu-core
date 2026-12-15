`timescale 1ns / 1ps

module ray_gen (
    input  logic clk,
    input  logic reset, // Async high reset

    input  logic [9:0]  drawX,
    input  logic [9:0]  drawY,
    input  logic        in_valid,

    input  logic [7:0]  cam_yaw,
    input  logic [7:0]  cam_pitch,
    input  logic [7:0]  cam_roll,
    input  logic [1:0] cam_pitch_frac = 2'd0,
    input  logic [3:0] cam_roll_frac = 4'd0,
    input  logic [3:0] cam_yaw_frac = 4'd0,
    input  logic        fpv_boost,

    output logic signed [15:0] ray_dir_x,
    output logic signed [15:0] ray_dir_y,
    output logic signed [15:0] ray_dir_z,
    output logic               ray_valid
);

    // Stage 1 of Pipeline: Raster to Screen Space

    // Q8.8 Screen Space Coords
    logic signed [15:0] u_val, v_val;
    logic signed [15:0] diff_x, diff_y;
    logic signed [15:0] r1_u, r1_v;

    logic        r1_valid;
    logic signed [15:0] fov_scale_frame;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) fov_scale_frame <= 16'sh0222;
        else if (in_valid && drawX == 10'd0 && drawY == 10'd0) begin
            if (fpv_boost) begin
                if (fov_scale_frame < 16'sh0238) fov_scale_frame <= fov_scale_frame + 16'sh0001;
            end else begin
                if (fov_scale_frame > 16'sh0222) fov_scale_frame <= fov_scale_frame - 16'sh0001;
            end
        end
    end

    always_comb begin: UV_CONVERT
        diff_x = $signed({6'd0, drawX}) - 16'd160;
        diff_y = 16'd120 - $signed({6'd0, drawY});

        u_val = 16'((32'(diff_x) * 32'(fov_scale_frame)) >>> 8);
        v_val = 16'((32'(diff_y) * 32'(fov_scale_frame)) >>> 8);
    end

    always_ff @(posedge clk or posedge reset) begin: UV_REGS
        if (reset) begin
            r1_u <= 16'd0;
            r1_v <= 16'd0;
            r1_valid <= 1'd0;
        end
        else begin
            r1_u <= u_val;
            r1_v <= v_val;
            r1_valid <= in_valid;
        end
    end

    logic signed [15:0] sin_y_comb, cos_y_comb, sin_y, cos_y;
    logic signed [15:0] sin_p_comb, cos_p_comb, sin_p, cos_p;
    logic signed [15:0] sin_r_comb, cos_r_comb, sin_r, cos_r;

    lut_sincos cam_yaw_sincos (
        .theta  (cam_yaw),
        .sin_out(sin_y_comb),
        .cos_out(cos_y_comb)
    );

    lut_sincos cam_pitch_sincos (
        .theta  (cam_pitch),
        .sin_out(sin_p_comb),
        .cos_out(cos_p_comb)
    );

    lut_sincos cam_roll_sincos (
        .theta  (cam_roll),
        .sin_out(sin_r_comb),
        .cos_out(cos_r_comb)
    );

    // Small-angle refinement for yaw, pitch, and roll (pipelined after lut_sincos)
    logic signed [15:0] r_sin_y_comb, r_cos_y_comb;
    logic signed [15:0] r_sin_p_comb, r_cos_p_comb;
    logic signed [15:0] r_sin_r_comb, r_cos_r_comb;
    logic [3:0]         r_cam_yaw_frac, r_cam_roll_frac;
    logic [1:0]         r_cam_pitch_frac;
    logic signed [15:0] sin_y_fine, cos_y_fine;
    logic signed [15:0] sin_p_fine, cos_p_fine;
    logic signed [15:0] sin_r_fine, cos_r_fine;

    always_comb begin
        logic [7:0] frac_y_12;
        frac_y_12 = ({4'd0, r_cam_yaw_frac} << 2) + ({4'd0, r_cam_yaw_frac} << 1);
        sin_y_fine = r_sin_y_comb + 16'((32'(r_cos_y_comb) * 32'($signed({1'b0, frac_y_12}))) >>> 12);
        cos_y_fine = r_cos_y_comb - 16'((32'(r_sin_y_comb) * 32'($signed({1'b0, frac_y_12}))) >>> 12);
    end
    
    always_comb begin
        logic [7:0] frac_p;
        frac_p = (r_cam_pitch_frac * 3) >>> 1;
        
        sin_p_fine = r_sin_p_comb + 16'((32'(r_cos_p_comb) * 32'($signed({1'b0, frac_p}))) >>> 8);
        cos_p_fine = r_cos_p_comb - 16'((32'(r_sin_p_comb) * 32'($signed({1'b0, frac_p}))) >>> 8);
    end
    
    always_comb begin
        logic [7:0] frac_r_12;
        frac_r_12 = ({4'd0, r_cam_roll_frac} << 2) + ({4'd0, r_cam_roll_frac} << 1);
        sin_r_fine = r_sin_r_comb + 16'((32'(r_cos_r_comb) * 32'($signed({1'b0, frac_r_12}))) >>> 12);
        cos_r_fine = r_cos_r_comb - 16'((32'(r_sin_r_comb) * 32'($signed({1'b0, frac_r_12}))) >>> 12);
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_sin_y_comb     <= 16'd0;
            r_cos_y_comb     <= 16'sh0100;
            r_sin_p_comb     <= 16'd0;
            r_cos_p_comb     <= 16'sh0100;
            r_sin_r_comb     <= 16'd0;
            r_cos_r_comb     <= 16'sh0100;
            r_cam_yaw_frac   <= 4'd0;
            r_cam_pitch_frac <= 2'd0;
            r_cam_roll_frac  <= 4'd0;
            sin_y <= 16'd0;
            cos_y <= 16'd0;
            sin_p <= 16'd0;
            cos_p <= 16'd0;
            sin_r <= 16'd0;
            cos_r <= 16'd0;
        end
        else begin
            r_sin_y_comb     <= sin_y_comb;
            r_cos_y_comb     <= cos_y_comb;
            r_sin_p_comb     <= sin_p_comb;
            r_cos_p_comb     <= cos_p_comb;
            r_sin_r_comb     <= sin_r_comb;
            r_cos_r_comb     <= cos_r_comb;
            r_cam_yaw_frac   <= cam_yaw_frac;
            r_cam_pitch_frac <= cam_pitch_frac;
            r_cam_roll_frac  <= cam_roll_frac;
            sin_y <= sin_y_fine;
            cos_y <= cos_y_fine;
            sin_p <= sin_p_fine;
            cos_p <= cos_p_fine;
            sin_r <= sin_r_fine;
            cos_r <= cos_r_fine;
        end
    end

    // Stage 2 of Pipeline: Camera Rotation and Direction Vector

    // Q8.8 Direction components left static for now
    logic signed [15:0] dx, dy, dz;
    logic signed [15:0] r2_dx, r2_dy, r2_dz;

    logic        r2_valid;

    always_comb begin: DIRECTION_SET
        dx = r1_u;
        dy = r1_v;
        dz = 16'sh0180;
    end

    always_ff @(posedge clk or posedge reset) begin: DIRECTION_REGS
        if (reset) begin
            r2_dx <= 16'd0;
            r2_dy <= 16'd0;
            r2_dz <= 16'd0;
            r2_valid <= 1'd0;
        end
        else begin
            r2_dx <= dx;
            r2_dy <= dy;
            r2_dz <= dz;
            r2_valid <= r1_valid;
        end
    end

    // Stage 3 of pipeline: Squared Vector Magnitude

    // Vector mags
    logic signed [15:0] sq_x, sq_y, sq_z;
    logic signed [15:0] S;
    logic signed [15:0] r3_dx, r3_dy, r3_dz;
    logic signed [15:0] r3_S;

    logic        r3_valid;

    always_comb begin: SQUARE_VECTORS
        sq_x = 16'((32'(r2_dx) * 32'(r2_dx)) >>> 8);
        sq_y = 16'((32'(r2_dy) * 32'(r2_dy)) >>> 8);
        sq_z = 16'((32'(r2_dz) * 32'(r2_dz)) >>> 8);
        S = sq_x + sq_y + sq_z;
    end

    always_ff @(posedge clk or posedge reset) begin: SQUARED_VECTORS_REGS
        if (reset) begin
            r3_dx <= 16'd0;
            r3_dy <= 16'd0;
            r3_dz <= 16'd0;
            r3_S <= 16'd0;
            r3_valid <= 1'd0;
        end
        else begin
            r3_dx <= r2_dx;
            r3_dy <= r2_dy;
            r3_dz <= r2_dz;
            r3_S <= S;
            r3_valid <= r2_valid;
        end
    end

    // Stage 4A of pipeline: Inverse Sqrt Table Lookup
    logic [15:0] lut_outa;
    logic [15:0] lut_outa_next;
    logic [5:0]  lut_addr;

    always_comb begin: INVERSE_SQRT_CALC
        if (r3_S <= 16'sd576)
            lut_addr = 6'd0;
        else if (r3_S >= 16'sd1584)
            lut_addr = 6'd63;
        else
            lut_addr = 6'((r3_S - 16'sd576) >> 4);
    end

    lut_inv_sqrt inv_sqrt_lut (
        .clka(clk),
        .addra(lut_addr),
        .douta(lut_outa),
        .douta_next(lut_outa_next)
    );

    // Stage 4A Pipeline Registers
    logic [15:0]        r4a_base;
    logic signed [15:0] r4a_diff;
    logic [3:0]         r4a_frac;
    logic signed [15:0] r4a_dx, r4a_dy, r4a_dz;
    logic               r4a_valid;

    always_ff @(posedge clk or posedge reset) begin: STAGE_4A_REGS
        if (reset) begin
            r4a_base  <= 16'd0;
            r4a_diff  <= 16'sd0;
            r4a_frac  <= 4'd0;
            r4a_dx    <= 16'sd0;
            r4a_dy    <= 16'sd0;
            r4a_dz    <= 16'sd0;
            r4a_valid <= 1'b0;
        end else begin
            r4a_base  <= lut_outa;
            r4a_diff  <= 16'($signed(lut_outa) - $signed(lut_outa_next));
            r4a_frac  <= r3_S[3:0];
            r4a_dx    <= r3_dx;
            r4a_dy    <= r3_dy;
            r4a_dz    <= r3_dz;
            r4a_valid <= r3_valid;
        end
    end

    // Stage 4B of pipeline: Linear Interpolation Multiplier
    logic [15:0]        interp_inv_norm;
    logic signed [15:0] r4b_dx, r4b_dy, r4b_dz;
    logic [15:0]        r4b_inv_norm;
    logic               r4b_valid;

    assign interp_inv_norm = r4a_base - 16'(((32'(r4a_diff) * 32'({12'd0, r4a_frac})) >> 4));

    always_ff @(posedge clk or posedge reset) begin: STAGE_4B_REGS
        if (reset) begin
            r4b_dx       <= 16'sd0;
            r4b_dy       <= 16'sd0;
            r4b_dz       <= 16'sd0;
            r4b_inv_norm <= 16'd0;
            r4b_valid    <= 1'b0;
        end else begin
            r4b_dx       <= r4a_dx;
            r4b_dy       <= r4a_dy;
            r4b_dz       <= r4a_dz;
            r4b_inv_norm <= interp_inv_norm;
            r4b_valid    <= r4a_valid;
        end
    end

    // Stage 5 of pipeline: Normalized Direction Vector
    logic signed [15:0] d_hat_x, d_hat_y, d_hat_z;
    logic               r5_valid;

    always_ff @(posedge clk or posedge reset) begin: NORMALIZE_DIRECTION
        if (reset) begin
            d_hat_x  <= 16'sd0;
            d_hat_y  <= 16'sd0;
            d_hat_z  <= 16'sd0;
            r5_valid <= 1'b0;
        end else begin
            d_hat_x  <= 16'((32'(r4b_dx) * 32'($signed({1'b0, r4b_inv_norm}))) >>> 16);
            d_hat_y  <= 16'((32'(r4b_dy) * 32'($signed({1'b0, r4b_inv_norm}))) >>> 16);
            d_hat_z  <= 16'((32'(r4b_dz) * 32'($signed({1'b0, r4b_inv_norm}))) >>> 16);
            r5_valid <= r4b_valid;
        end
    end

    logic signed [15:0] x1, x2, y1, y2, z1, z2;
    logic               r6_valid, r7_valid;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            x1 <= 16'd0;
            y1 <= 16'd0;
            z1 <= 16'd0;
            r6_valid <= 1'b0;
        end else begin
            x1 <= 16'((32'(d_hat_x) * 32'(cos_r) - 32'(d_hat_y) * 32'(sin_r)) >>> 8);
            y1 <= 16'((32'(d_hat_x) * 32'(sin_r) + 32'(d_hat_y) * 32'(cos_r)) >>> 8);
            z1 <= d_hat_z;
            r6_valid <= r5_valid;
        end
    end

    // Stage 7 Camera Pitch
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            x2 <= 16'd0;
            y2 <= 16'd0;
            z2 <= 16'd0;
            r7_valid <= 1'b0;
        end else begin
            x2 <= x1;
            y2 <= 16'((32'(y1) * 32'(cos_p) - 32'(z1) * 32'(sin_p)) >>> 8);
            z2 <= 16'((32'(y1) * 32'(sin_p) + 32'(z1) * 32'(cos_p)) >>> 8);
            r7_valid <= r6_valid;
        end
    end

    // Stage 8 Camera Yaw
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            ray_dir_x <= 16'd0;
            ray_dir_y <= 16'd0;
            ray_dir_z <= 16'd0;
            ray_valid <= 1'd0;
        end else begin
            ray_dir_x <= 16'((32'(x2) * 32'(cos_y) + 32'(z2) * 32'(sin_y)) >>> 8);
            ray_dir_y <= y2;
            ray_dir_z <= 16'((32'(-x2) * 32'(sin_y) + 32'(z2) * 32'(cos_y)) >>> 8);
            ray_valid <= r7_valid;
        end
    end

endmodule
