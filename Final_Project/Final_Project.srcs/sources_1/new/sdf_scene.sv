`timescale 1ns / 1ps

module sdf_scene(
    input  logic clk,
    input  logic reset, // Async high reset

    input  logic signed [15:0] pos_x_in,
    input  logic signed [15:0] pos_y_in,
    input  logic signed [15:0] pos_z_in,
    input  logic               in_valid,

    input  logic               carve_en,
    input  logic signed [15:0] carve_x,
    input  logic signed [15:0] carve_y,
    input  logic signed [15:0] carve_z,
    input  logic signed [15:0] carve_radius,
    input  logic        [1:0]  surface_mode,
    input  logic        [1:0]  tool_shape,
    input  logic        [7:0]  anim_phase,

    input  logic        [3:0]  ray_tag_in,
    output logic        [3:0]  ray_tag_out,
    output logic signed [15:0] pos_x_out, pos_y_out, pos_z_out,

    output logic signed [15:0] dist_out,
    output logic               out_valid
);

    // Macros
    function automatic logic signed [15:0] max2(input logic signed [15:0] a, input logic signed [15:0] b);
        logic signed [15:0] temp;
        temp = (a > b) ? a : b;
        return temp;
    endfunction
    function automatic logic signed [15:0] max3(input logic signed [15:0] a, input logic signed [15:0] b, input logic signed [15:0] c);
        logic signed [15:0] temp;
        temp = max2(max2(a, b), c);
        return temp;
    endfunction
    function automatic logic signed [15:0] min2(input logic signed [15:0] a, input logic signed [15:0] b);
        logic signed [15:0] temp;
        temp = (a < b) ? a : b;
        return temp;
    endfunction
    function automatic logic signed [15:0] min3(input logic signed [15:0] a, input logic signed [15:0] b, input logic signed [15:0] c);
        logic signed [15:0] temp;
        temp = min2(min2(a, b), c);
        return temp;
    endfunction
    function automatic logic signed [15:0] clamp(input logic signed [15:0] val, input logic signed [15:0] low, input logic signed [15:0] high);
        logic signed [15:0] temp;
        temp = (val < low) ? low : ((val > high) ? high : val);
        return temp;
    endfunction


    // Represents a 1 radius sphere at (0, 0, 0)
    localparam logic signed [15:0] center_x = 16'sh0000;
    localparam logic signed [15:0] center_y = 16'sh0000;
    localparam logic signed [15:0] center_z = 16'sh0000;
    localparam logic signed [15:0] radius   = 16'sh0100;

    // 14-stage position shift registers (aligned with registered Cycle 14 output)
    logic signed [15:0] pos_x [0:13];
    logic signed [15:0] pos_y [0:13];
    logic signed [15:0] pos_z [0:13];
    logic signed [15:0] r_sin_x_comb, r_sin_y_comb, r_sin_z_comb, r_sin_x2_comb, r_sin_y2_comb, r_sin_z2_comb;
    logic signed [15:0] r_cos_x_comb, r_cos_y_comb, r_cos_z_comb, r_cos_x2_comb, r_cos_y2_comb, r_cos_z2_comb;
    logic signed [15:0] r_sin_x, r_sin_y, r_sin_z, r_sin_x2, r_sin_y2, r_sin_z2;
    logic signed [15:0] r_cos_x, r_cos_y, r_cos_z, r_cos_x2, r_cos_y2, r_cos_z2 ;
    logic [7:0] gx, gy, gz, gx2, gy2, gz2;

    // 13-stage carve_en shift register to align with square root outputs
    logic carve_en_pipe [0:11];
    logic cur_carve_en;
    assign cur_carve_en = carve_en_pipe[11];

    //
    // Input Combinational Differences (Cycle 0)
    //
    
    logic signed [15:0] diff_x, diff_y, diff_z;
    logic signed [15:0] carve_diff_x, carve_diff_y, carve_diff_z;
    logic signed [15:0] ax_c0, ay_c0, az_c0;
    logic signed [15:0] r_cdx, r_cdy, r_cdz;
    logic signed [15:0] r_ax, r_ay, r_az;
    logic signed [15:0] carve_off_c1;

    logic signed [15:0] bx, by, bz;
    logic signed [15:0] tx, ty, tz, r_tx, r_ty, r_tz;
    logic signed [15:0] box_in, rho_xy, p1, p2, cy_clamp;

    always_comb begin: SDF_INPUT_DIFFS
        diff_x = pos_x_in - center_x;
        diff_y = pos_y_in - center_y;
        diff_z = pos_z_in - center_z;

        carve_diff_x = pos_x_in - carve_x;
        carve_diff_y = pos_y_in - carve_y;
        carve_diff_z = pos_z_in - carve_z;

        ax_c0 = (carve_diff_x > 0) ? carve_diff_x : -carve_diff_x;
        ay_c0 = (carve_diff_y > 0) ? carve_diff_y : -carve_diff_y;
        az_c0 = (carve_diff_z > 0) ? carve_diff_z : -carve_diff_z;
    end

    // Cycle 1 -> Cycle 2 Tool Shape Handling (from registered r_cd* and r_a*)
    always_comb begin
        bx = r_ax - carve_radius;
        by = r_ay - carve_radius;
        bz = r_az - carve_radius;

        box_in = min2(max3(bx, by, bz), 16'sh0000);
        p1 = max2(r_ax, r_ay) + (min2(r_ax, r_ay) >>> 3);
        p2 = max2(r_ax, r_ay) - (max2(r_ax, r_ay) >>> 3) + (min2(r_ax, r_ay) >>> 1);
        rho_xy = max2(p1, p2);
        cy_clamp = clamp(r_cdy, -carve_radius, carve_radius);

        case (tool_shape)
            2'b00: begin // Sphere
                tx = r_cdx;
                ty = r_cdy;
                tz = r_cdz;
                carve_off_c1 = -carve_radius;
            end
            2'b01: begin // Box
                tx = max2(bx, 16'sh0000);
                ty = max2(by, 16'sh0000);
                tz = max2(bz, 16'sh0000);
                carve_off_c1 = box_in;
            end
            2'b10: begin // Capsule on Y
                tx = r_cdx;
                ty = r_cdy - cy_clamp;
                tz = r_cdz;
                carve_off_c1 = -(carve_radius >>> 1);
            end
            2'b11: begin // Torus on XY
                tx = rho_xy - carve_radius;
                ty = 16'sh0000;
                tz = r_cdz;
                carve_off_c1 = -(carve_radius >>> 2);
            end
        endcase
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_cdx <= 16'sh0000;
            r_cdy <= 16'sh0000;
            r_cdz <= 16'sh0000;
            r_ax  <= 16'sh0000;
            r_ay  <= 16'sh0000;
            r_az  <= 16'sh0000;
            r_tx  <= 16'sh0000;
            r_ty  <= 16'sh0000;
            r_tz  <= 16'sh0000;
        end else begin
            // Cycle 1 registers: diff + abs
            r_cdx <= carve_diff_x;
            r_cdy <= carve_diff_y;
            r_cdz <= carve_diff_z;
            r_ax  <= ax_c0;
            r_ay  <= ay_c0;
            r_az  <= az_c0;
            // Cycle 2 registers: 4-shape pre-op output
            r_tx  <= tx;
            r_ty  <= ty;
            r_tz  <= tz;
        end
    end

    // Surface Mode Handling
    always_comb begin
        gx2 = 8'd0;
        gy2 = 8'd0;
        gz2 = 8'd0;

        case (surface_mode)
            2'b00: begin // Default: Sphere only
                gx = 8'd0;
                gy = 8'd0;
                gz = 8'd0;
            end
            2'b01: begin // Gyroid
                gx = pos_x_in[7:0] + anim_phase;
                gy = pos_y_in[7:0] - anim_phase;
                gz = pos_z_in[7:0] + anim_phase;
            end
            2'b10: begin // Rocky
                gx  = pos_x_in[8:1] + pos_z_in[9:2];
                gy  = pos_y_in[8:1] - pos_x_in[9:2];
                gz  = pos_z_in[8:1] + pos_y_in[9:2];

                gx2 = {pos_x_in[6:0], 1'b0} - pos_y_in[7:0] + 8'd37 + anim_phase;
                gy2 = {pos_y_in[6:0], 1'b0} + pos_z_in[7:0] + 8'd91 - anim_phase;
                gz2 = {pos_z_in[6:0], 1'b0} - pos_x_in[7:0] + 8'd149;
            end
            2'b11: begin // Ribbing
                gx = {carve_diff_x[4:0], 3'b0} + {anim_phase[6:0], 1'b0};
                gy = {carve_diff_y[4:0], 3'b0} + {anim_phase[6:0], 1'b0};
                gz = {carve_diff_z[4:0], 3'b0} + {anim_phase[6:0], 1'b0};
            end
            default: begin // Fallback to Sphere only
                gx = 8'd0;
                gy = 8'd0;
                gz = 8'd0;
            end
        endcase
    end

    //
    // Stage 1 Component Square Registers (Cycle 1)
    //

    logic [23:0] r_sq_x, r_sq_y, r_sq_z;
    logic [23:0] r_carve_sq_x, r_carve_sq_y, r_carve_sq_z;
    logic        r_in_valid;
    logic [3:0]  r_ray_tag;

    logic signed [15:0] carve_off_pipe [0:11];

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_sq_x       <= 24'd0;
            r_sq_y       <= 24'd0;
            r_sq_z       <= 24'd0;
            r_carve_sq_x <= 24'd0;
            r_carve_sq_y <= 24'd0;
            r_carve_sq_z <= 24'd0;
            r_in_valid   <= 1'b0;
            r_ray_tag    <= 4'd0;

            r_sin_x <= 16'sh0000;
            r_sin_y <= 16'sh0000;
            r_sin_z <= 16'sh0000;
            r_cos_x <= 16'sh0100;
            r_cos_y <= 16'sh0100;
            r_cos_z <= 16'sh0100;
            r_sin_x2 <= 16'sh0000;
            r_sin_y2 <= 16'sh0000;
            r_sin_z2 <= 16'sh0000;
            r_cos_x2 <= 16'sh0100;
            r_cos_y2 <= 16'sh0100;
            r_cos_z2 <= 16'sh0100;

            for (int i = 0; i < 14; i++) begin
                pos_x[i] <= 16'sh0000;
                pos_y[i] <= 16'sh0000;
                pos_z[i] <= 16'sh0000;
            end
            for (int i = 0; i < 12; i++) begin
                carve_off_pipe[i] <= 16'sh0000;
            end
            for (int i = 0; i < 12; i++) begin
                carve_en_pipe[i] <= 1'b0;
            end
        end else begin // Had to specify unsigned casts to avoid warnings
            r_sq_x       <= $unsigned(24'((32'(diff_x) * 32'(diff_x))));
            r_sq_y       <= $unsigned(24'((32'(diff_y) * 32'(diff_y))));
            r_sq_z       <= $unsigned(24'((32'(diff_z) * 32'(diff_z))));
            r_carve_sq_x <= $unsigned(24'((32'(r_tx) * 32'(r_tx)))); // These are Cycle 2
            r_carve_sq_y <= $unsigned(24'((32'(r_ty) * 32'(r_ty))));
            r_carve_sq_z <= $unsigned(24'((32'(r_tz) * 32'(r_tz))));

            r_in_valid   <= in_valid;
            r_ray_tag    <= ray_tag_in;

            r_sin_x <= r_sin_x_comb;
            r_sin_y <= r_sin_y_comb;
            r_sin_z <= r_sin_z_comb;
            r_cos_x <= r_cos_x_comb;
            r_cos_y <= r_cos_y_comb;
            r_cos_z <= r_cos_z_comb;
            r_sin_x2 <= r_sin_x2_comb;
            r_sin_y2 <= r_sin_y2_comb;
            r_sin_z2 <= r_sin_z2_comb;
            r_cos_x2 <= r_cos_x2_comb;
            r_cos_y2 <= r_cos_y2_comb;
            r_cos_z2 <= r_cos_z2_comb;

            pos_x[0] <= pos_x_in;
            pos_y[0] <= pos_y_in;
            pos_z[0] <= pos_z_in;
            for (int i = 1; i < 14; i++) begin
                pos_x[i] <= pos_x[i-1];
                pos_y[i] <= pos_y[i-1];
                pos_z[i] <= pos_z[i-1];
            end

            carve_off_pipe[0] <= carve_off_c1;
            for (int i = 1; i < 12; i++) begin
                carve_off_pipe[i] <= carve_off_pipe[i-1];
            end

            carve_en_pipe[0] <= carve_en;
            for (int i = 1; i < 12; i++) begin
                carve_en_pipe[i] <= carve_en_pipe[i-1];
            end
        end
    end

    assign pos_x_out = pos_x[13];
    assign pos_y_out = pos_y[13];
    assign pos_z_out = pos_z[13];

    // Sincos for gyroid and other modes
    lut_sincos gx_sincos (
        .theta  (gx),
        .sin_out(r_sin_x_comb),
        .cos_out(r_cos_x_comb)
    );

    lut_sincos gy_sincos (
        .theta  (gy),
        .sin_out(r_sin_y_comb),
        .cos_out(r_cos_y_comb)
    );

    lut_sincos gz_sincos (
        .theta  (gz),
        .sin_out(r_sin_z_comb),
        .cos_out(r_cos_z_comb)
    );

    lut_sincos gx2_sincos (
        .theta  (gx2),
        .sin_out(r_sin_x2_comb),
        .cos_out(r_cos_x2_comb)
    );

    lut_sincos gy2_sincos (
        .theta  (gy2),
        .sin_out(r_sin_y2_comb),
        .cos_out(r_cos_y2_comb)
    );

    lut_sincos gz2_sincos (
        .theta  (gz2),
        .sin_out(r_sin_z2_comb),
        .cos_out(r_cos_z2_comb)
    );

    //
    // Get gyroid sum and delay to match sqrt_sq_D
    //

    logic signed [15:0] g_px, g_py, g_pz, g_px2, g_py2, g_pz2;
    logic signed [15:0] oct1, oct2;
    logic signed [15:0] r_sin_x_d1;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            g_px <= 16'sh0000;
            g_py <= 16'sh0000;
            g_pz <= 16'sh0000;
            g_px2 <= 16'sh0000;
            g_py2 <= 16'sh0000;
            g_pz2 <= 16'sh0000;
            r_sin_x_d1 <= 16'sh0000;
        end else begin
            g_px <= 16'((32'(r_sin_x) * 32'(r_cos_y)) >>> 6);
            g_py <= 16'((32'(r_sin_y) * 32'(r_cos_z)) >>> 6);
            g_pz <= 16'((32'(r_sin_z) * 32'(r_cos_x)) >>> 6);
            g_px2 <= 16'((32'(r_sin_x2) * 32'(r_cos_y2)) >>> 6);
            g_py2 <= 16'((32'(r_sin_y2) * 32'(r_cos_z2)) >>> 6);
            g_pz2 <= 16'((32'(r_sin_z2) * 32'(r_cos_x2)) >>> 6);

            r_sin_x_d1 <= (r_sin_x <<< 2);
        end
    end

    assign oct1 = g_px + g_py + g_pz;
    assign oct2 = g_px2 + g_py2 + g_pz2;

    logic signed [15:0] g_sum;
    logic signed [15:0] g_sum_pipe [0:9]; // 10 cycle delay to match sqrt_sq_D

    logic signed [15:0] g_bias_c3;
    assign g_bias_c3 = oct1 + 16'sh00C0; // +ve = More open, -ve = Thicker

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            g_sum <= 16'sh0000;

            for (int i = 0; i < 10; i++) begin
                g_sum_pipe[i] <= 16'sh0000;
            end
        end else begin
            case (surface_mode)
                2'd1:    g_sum <= (g_bias_c3 >>> 4) + (g_bias_c3 >>> 5);         // Pre-scaled Gyroid
                2'd2:    g_sum <= (oct1 >>> 4) + (oct2 >>> 6) - (radius <<< 2);  // Pre-scaled Rocky FBM with -radius folded
                2'd3:    g_sum <= (r_sin_x_d1 >>> 6) + 16'sh0020;                // Pre-scaled Ribbing with bevel +8 folded
                default: g_sum <= 16'sh0000;
            endcase

            g_sum_pipe[0] <= g_sum;
            for (int i = 1; i < 10; i++) begin
                g_sum_pipe[i] <= g_sum_pipe[i-1];
            end
        end
    end

    //
    // 3-Term Sum into Square Root (Cycle 1 -> Cycle 2)
    //

    logic [23:0] comb_sq_D;
    logic [23:0] comb_carve_sq_D;

    assign comb_sq_D       = r_sq_x + r_sq_y + r_sq_z;
    assign comb_carve_sq_D = r_carve_sq_x + r_carve_sq_y + r_carve_sq_z;

    //
    // 12-Stage Square Root Pipelines (Cycles 1 to 13)
    //

    logic signed [15:0] sqrt_sq_D;
    logic signed [15:0] carve_sqrt_sq_D;
    logic               out_valid_sphere;
    logic [3:0]         sqrt_tag_out;

    fixed_point_sqrt_q8_8 #(.STAGES(12), .FRAC_OUT(10)) sqrt_inst (
        .clk(clk),
        .rst_n(!reset),
        .in_valid(r_in_valid),
        .radicand(comb_sq_D),
        .root(sqrt_sq_D),
        .out_valid(out_valid_sphere),
        .tag_in(r_ray_tag),
        .tag_out(sqrt_tag_out)
    );

    fixed_point_sqrt_q8_8 #(.STAGES(10), .FRAC_OUT(9)) carve_sqrt_inst (
        .clk(clk),
        .rst_n(!reset),
        .in_valid(r_in_valid && carve_en_pipe[0]),
        .radicand(comb_carve_sq_D),
        .root(carve_sqrt_sq_D),
        .out_valid(),
        .tag_in(4'd0),
        .tag_out()
    );

    //
    // Cycle 13 Combinational Distance Evaluation -> Cycle 14 Output Registers
    //

    logic signed [15:0] dist_sphere;
    logic signed [15:0] dist_carve;
    logic signed [15:0] dist_gyroid;
    logic signed [15:0] d_carve_mod;
    logic signed [15:0] comb_dist_out;
    logic signed [15:0] d_raw;
    logic signed [15:0] d_base;
    logic signed [15:0] g_val;

    always_comb begin: SDF_OUTPUT_EVAL
        dist_sphere = sqrt_sq_D - ((surface_mode == 2'b11) ? ((radius + 16'sh0008) <<< 2) : (radius <<< 2));
        dist_carve  = (carve_sqrt_sq_D <<< 1) + (carve_off_pipe[11] <<< 2);
        g_val       = g_sum_pipe[9];

        dist_gyroid = g_val;
        d_raw       = sqrt_sq_D + g_val; // -radius already folded at Cycle 3
        d_carve_mod = dist_carve + g_val; // +16'sh0008 bevel already folded at Cycle 3

        case (surface_mode)
            2'b00: begin // Sphere only
                d_base = dist_sphere;
            end
            2'b01: begin // Gyroid
                d_base = (dist_sphere > dist_gyroid) ? dist_sphere : dist_gyroid;
            end
            2'b10: begin // Rocky
                d_base = d_raw - (d_raw >>> 2);
            end
            default: begin // Mode 3 (Ribbing + Bevel) & fallback
                d_base = dist_sphere;
            end
        endcase

        if (cur_carve_en) begin
            if (surface_mode == 2'b11) begin // Ribbing + Bevel (folded inside max)
                comb_dist_out = (d_base > -d_carve_mod) ? d_base : -d_carve_mod;
            end else begin
                comb_dist_out = (d_base > -dist_carve) ? d_base : -dist_carve;
            end
        end else begin
            comb_dist_out = d_base;
        end
    end

    always_ff @(posedge clk or posedge reset) begin: SDF_OUTPUT_REG
        if (reset) begin
            dist_out    <= 16'sh0000;
            out_valid   <= 1'b0;
            ray_tag_out <= 4'd0;
        end else begin
            dist_out    <= comb_dist_out;
            out_valid   <= out_valid_sphere;
            ray_tag_out <= sqrt_tag_out;
        end
    end

endmodule
