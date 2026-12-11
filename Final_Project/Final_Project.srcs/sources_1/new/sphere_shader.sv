`timescale 1ns / 1ps

module sphere_shader (
    input  logic               clk,
    input  logic               reset,
    input  logic               hit,
    input  logic        [1:0]  sphere_material,
    input  logic        [7:0]  wave_blend,
    input  logic        [8:0]  ao_in,
    input  logic        [3:0]  mat_id,
    input  logic        [7:0]  anim_phase,
    input  logic signed [15:0] ray_t,
    input  logic signed [15:0] ray_dir_x,
    input  logic signed [15:0] ray_dir_y,
    input  logic signed [15:0] ray_dir_z,
    input  logic signed [15:0] norm_x,
    input  logic signed [15:0] norm_y,
    input  logic signed [15:0] norm_z,
    input  logic signed [15:0] light_dir_x,
    input  logic signed [15:0] light_dir_y,
    input  logic signed [15:0] light_dir_z,
    input  logic signed [15:0] half_x,
    input  logic signed [15:0] half_y,
    input  logic signed [15:0] half_z,
    input  logic signed [15:0] hit_x,
    input  logic signed [15:0] hit_z,
    input  logic signed [15:0] char_x,
    input  logic signed [15:0] char_z,
    input  logic signed [15:0] char_sin_yaw,
    input  logic signed [15:0] char_cos_yaw,
    input  logic        [7:0]  char_speed,
    input  logic signed [15:0] land_x,
    input  logic signed [15:0] land_z,
    input  logic signed [15:0] shockwave_r,
    input  logic in_shadow,
    input logic in_underwater,
    input logic [7:0] water_depth,
    input logic signed [7:0] water_gx,
    input logic signed [7:0] water_gz,
    input logic [1:0] water_foam,

    input  logic [1:0] debug_view_mode,
    input  logic [6:0] steps,

    output logic        [15:0] shaded_output
);


    // Function defs
    function automatic logic [7:0] clamp(input logic signed [15:0] val, input logic signed [15:0] low, input logic signed [15:0] high);
        logic signed [15:0] temp;
        temp = (val < low) ? low : ((val > high) ? high : val);
        return temp;
    endfunction
    function automatic logic signed [8:0] clamp9(input logic signed [8:0] val, input logic signed [8:0] low, input logic signed [8:0] high);
        logic signed [8:0] temp;
        temp = (val < low) ? low : ((val > high) ? high : val);
        return temp;
    endfunction
    function automatic logic [7:0] lerp8(input logic [7:0] c1, input logic [7:0] c2, input logic [7:0] t8);
        logic signed [8:0] delta;
        logic [7:0] temp;
        delta = $signed({1'b0, c2}) - $signed({1'b0, c1});
        temp = $unsigned(8'($signed({1'b0, c1}) + 9'((18'(delta) * 18'($signed({1'b0, t8}))) >>> 8)));
        return temp;
    endfunction
    function automatic logic [15:0] abs(input logic signed [15:0] val);
        logic signed [15:0] temp;
        temp = (val < 16'sh0000) ? -val : val;
        return temp;
    endfunction
    function automatic logic [7:0] triangle(input logic [7:0] val); // Triangle wave 0..127 (explicit 7-bit invert, no 8-bit ~ extension)
        return {1'b0, (val[7] ? ~val[6:0] : val[6:0])};
    endfunction

    //
    // Stage 1A
    // Component Multiplications in Parallel (6 independent un-cascaded DSPs)
    //

    logic signed [31:0] p_lx, p_ly, p_lz;
    logic signed [31:0] p_hx, p_hy, p_hz;
    logic signed [31:0] p_nvx, p_nvy, p_nvz;

    logic [8:0]         st0_ao;
    logic               st0_hit;
    logic [3:0]         st0_mat_id;
    logic [1:0]         st0_coral_var;
    logic [7:0]         st0_wave_blend;
    logic signed [15:0] st0_ray_t;
    logic signed [15:0] st0_ray_dir_x, st0_ray_dir_y, st0_ray_dir_z;
    logic signed [15:0] st0_dx, st0_dz;
    logic        [15:0] st0_rdx, st0_rdz;
    logic               st0_in_shadow;
    logic               st0_underwater;
    logic [7:0]         st0_water_depth;
    
    // Debug pipeline registers for stages 1A to 6B (7 register stages)
    logic [15:0] st0_dbg_rgb565_pipe [0:8];
    logic signed [15:0] st0_char_sin_yaw, st0_char_cos_yaw;

    logic [7:0] dbg_r, dbg_g, dbg_b;
    logic [15:0] dbg_rgb565_in;
    logic [15:0] abs_nx, abs_ny, abs_nz;
    logic [5:0] dbg_s;
    logic [7:0] dbg_ramp;

    // Continuous anim_phase / 8 divider: steps +1 every 8th anim_phase change,
    // seam-free across the 255->0 wrap (anim_phase >> 3 is not wrap-continuous).
    logic [7:0] anim_prev;
    logic [2:0] slow_div_cnt;
    logic [7:0] anim_slow8;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            anim_prev    <= 8'd0;
            slow_div_cnt <= 3'd0;
            anim_slow8   <= 8'd0;
        end else if (anim_phase != anim_prev) begin
            anim_prev <= anim_phase;
            if (slow_div_cnt == 3'd7) begin
                slow_div_cnt <= 3'd0;
                anim_slow8   <= anim_slow8 + 8'd1;
            end else begin
                slow_div_cnt <= slow_div_cnt + 3'd1;
            end
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            p_lx <= 32'sd0;
            p_ly <= 32'sd0;
            p_lz <= 32'sd0;
            p_hx <= 32'sd0;
            p_hy <= 32'sd0;
            p_hz <= 32'sd0;
            st0_ao <= 9'd0;
            st0_hit <= 1'b0;
            st0_mat_id <= 4'd0;
            st0_wave_blend <= 8'd0;
            st0_ray_t <= 16'sh0000;
            st0_ray_dir_x <= 16'sh0000;
            st0_ray_dir_y <= 16'sh0000;
            st0_ray_dir_z <= 16'sh0100;
            st0_dx <= 16'sh0000;
            st0_dz <= 16'sh0000;
            st0_rdx <= 16'd0;
            st0_rdz <= 16'd0;
            st0_in_shadow <= 1'b0;
            st0_coral_var <= 2'd0;
        end else begin
            if (hit == 1'b0) begin
                p_lx <= 32'(ray_dir_x) * 32'(light_dir_x);
                p_ly <= 32'(ray_dir_y) * 32'(light_dir_y);
                p_lz <= 32'(ray_dir_z) * 32'(light_dir_z);
            end else begin
                p_lx <= 32'(norm_x) * 32'(light_dir_x);
                p_ly <= 32'(norm_y) * 32'(light_dir_y);
                p_lz <= 32'(norm_z) * 32'(light_dir_z);
            end
            p_hx <= 32'(norm_x) * 32'(half_x);
            p_hy <= 32'(norm_y) * 32'(half_y);
            p_hz <= 32'(norm_z) * 32'(half_z);
            p_nvx <= 32'(norm_x) * 32'(ray_dir_x);
            p_nvy <= 32'(norm_y) * 32'(ray_dir_y);
            p_nvz <= 32'(norm_z) * 32'(ray_dir_z);
            st0_ao         <= ao_in;
            st0_hit        <= hit;
            st0_mat_id     <= mat_id;
            st0_wave_blend <= wave_blend;
            st0_ray_t      <= ray_t;
            st0_ray_dir_x  <= ray_dir_x;
            st0_ray_dir_y  <= ray_dir_y;
            st0_ray_dir_z  <= ray_dir_z;
            st0_dx         <= hit_x - char_x;
            st0_dz         <= hit_z - char_z;
            st0_char_sin_yaw <= char_sin_yaw;
            st0_char_cos_yaw <= char_cos_yaw;
            st0_rdx        <= abs(hit_x - land_x);
            st0_rdz        <= abs(hit_z - land_z);
            st0_in_shadow  <= in_shadow;
            st0_coral_var  <= {hit_x[10] ^ hit_z[9] ^ hit_x[11], hit_x[9] ^ hit_z[10] ^ hit_z[11]};
            st0_underwater <= in_underwater;
            st0_water_depth <= water_depth;
        end
    end

    //
    // Stage 1B
    // Fast Adder Tree Sum and Clamping into Stage 1 Registers
    //

    logic signed [31:0] dp_sum;
    logic signed [31:0] hdp_sum;
    logic signed [31:0] nv_sum;
    logic signed [15:0] dp_comb;
    logic signed [15:0] hdp_comb;
    logic signed [15:0] nv_comb;

    assign dp_sum  = p_lx + p_ly + p_lz;
    assign hdp_sum = p_hx + p_hy + p_hz;
    assign nv_sum = p_nvx + p_nvy + p_nvz;

    assign dp_comb  = 16'(dp_sum >>> 8);
    // Q2.14
    assign hdp_comb = 16'(hdp_sum >>> 2);
    assign nv_comb  = 16'(nv_sum >>> 8);

    logic signed [15:0] st1_dot;
    logic signed [15:0] st1_nv;
    logic signed [15:0] st1_half;
    logic signed [15:0] st1_ray_t;
    logic signed [15:0] st1_ray_dir_x;
    logic signed [15:0] st1_ray_dir_y;
    logic signed [15:0] st1_ray_dir_z;
    logic               st1_in_shadow;
    logic               st1_spec_valid;
    logic               st1_hit;
    logic        [8:0]  st1_ao;
    logic [3:0]         st1_mat_id;
    logic [1:0]         st1_coral_var;
    logic        [7:0]  st1_wave_blend;
    logic signed [15:0] st1_along;
    logic signed [15:0] st1_across_s;
    logic signed [15:0] st1_r_dist;
    logic               st1_underwater;
    logic [7:0]         st1_water_depth;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st1_dot        <= 16'sh0000;
            st1_nv         <= 16'sh0000;
            st1_half       <= 16'sh0000;
            st1_ray_t      <= 16'sh0000;
            st1_spec_valid <= 1'b0;
            st1_ao         <= 9'd0;
            st1_ray_dir_x  <= 16'sh0000;
            st1_ray_dir_y  <= 16'sh0000;
            st1_ray_dir_z  <= 16'sh0000;
            st1_mat_id     <= 4'd0;
            st1_wave_blend <= 8'd0;
            st1_hit        <= 1'b0;
            st1_along      <= 16'sh0000;
            st1_across_s   <= 16'sh0000;
            st1_r_dist     <= 16'sh0000;
            st1_in_shadow  <= 1'b0;
            st1_coral_var <= 2'd0;
        end else begin
            st1_dot        <= dp_comb;
            st1_nv         <= -nv_comb;
            st1_half       <= (hdp_comb[15] == 1'b0) ? hdp_comb : 16'sh0000;
            st1_ray_t      <= st0_ray_t;
            st1_spec_valid <= (dp_comb > 16'sh0000) && (hdp_comb[15] == 1'b0);
            st1_ao         <= st0_ao;
            st1_ray_dir_x  <= st0_ray_dir_x;
            st1_ray_dir_y  <= st0_ray_dir_y;
            st1_ray_dir_z  <= st0_ray_dir_z;
            st1_mat_id     <= st0_mat_id;
            st1_wave_blend <= st0_wave_blend;
            st1_hit        <= st0_hit;
            st1_in_shadow  <= st0_in_shadow;
            st1_along      <= 16'((32'(st0_dx) * 32'(st0_char_sin_yaw) + 32'(st0_dz) * 32'(st0_char_cos_yaw)) >>> 8);
            st1_across_s   <= 16'((32'(st0_dx) * 32'(st0_char_cos_yaw) - 32'(st0_dz) * 32'(st0_char_sin_yaw)) >>> 8);
            st1_r_dist     <= (st0_rdx > st0_rdz) ? $signed(st0_rdx + (st0_rdz >> 1)) : $signed(st0_rdz + (st0_rdx >> 1));
            st1_coral_var <= st0_coral_var;
            st1_underwater <= st0_underwater;
            st1_water_depth <= st0_water_depth;
        end
    end

    //
    // Stage 2
    // Specular S2 = S1^2
    //

    logic signed [31:0] s2_mult;
    logic signed [15:0] s2_comb;

    // Q4.28
    assign s2_mult = 32'(st1_half) * 32'(st1_half);
    assign s2_comb = 16'(s2_mult >>> 14);

    logic signed [15:0] st2_dot;
    logic signed [15:0] st2_nv;
    logic signed [15:0] st2_s2;
    logic signed [15:0] st2_ray_t;
    logic signed [15:0] st2_ray_dir_x;
    logic signed [15:0] st2_ray_dir_y;
    logic signed [15:0] st2_ray_dir_z;
    logic        [7:0]  st2_wave_blend;
    logic [3:0]         st2_mat_id;
    logic [1:0]         st2_coral_var;
    logic               st2_spec_valid;
    logic        [8:0]  st2_ao;
    logic               st2_hit;
    logic signed [15:0] st2_along;
    logic signed [15:0] st2_across;
    logic signed [15:0] st2_ring_err;
    logic               st2_in_shadow;
    logic               st2_underwater;
    logic [7:0]         st2_water_depth;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st2_dot        <= 16'sh0000;
            st2_nv         <= 16'sh0000;
            st2_s2         <= 16'sh0000;
            st2_ray_t      <= 16'sh0000;
            st2_spec_valid <= 1'b0;
            st2_ao         <= 9'd0;
            st2_ray_dir_x  <= 16'sh0000;
            st2_ray_dir_y  <= 16'sh0000;
            st2_ray_dir_z  <= 16'sh0000;
            st2_mat_id     <= 4'd0;
            st2_wave_blend <= 8'd0;
            st2_hit        <= 1'b0;
            st2_along      <= 16'sh0000;
            st2_across     <= 16'sh0000;
            st2_ring_err   <= 16'sh0000;
            st2_in_shadow  <= 1'b0;
            st2_coral_var <= 2'd0;
        end else begin
            st2_dot        <= st1_dot;
            st2_nv         <= st1_nv;
            st2_s2         <= st1_spec_valid ? s2_comb : 16'sh0000;
            st2_ray_t      <= st1_ray_t;
            st2_spec_valid <= st1_spec_valid;
            st2_hit        <= st1_hit;
            st2_ray_dir_x  <= st1_ray_dir_x;
            st2_ray_dir_y  <= st1_ray_dir_y;
            st2_ray_dir_z  <= st1_ray_dir_z;
            st2_mat_id     <= st1_mat_id;
            st2_wave_blend <= st1_wave_blend;
            st2_ao         <= st1_ao;
            st2_along      <= st1_along;
            st2_across     <= $signed(abs(st1_across_s));
            st2_ring_err   <= $signed(abs(st1_r_dist - shockwave_r));
            st2_in_shadow  <= st1_in_shadow;
            st2_coral_var <= st1_coral_var;
            st2_underwater <= st1_underwater;
            st2_water_depth <= st1_water_depth;
        end
    end

    //
    // Stage 3
    // Specular S4 = S2^2
    //
    logic signed [31:0] s4_mult;
    logic signed [15:0] s4_comb;
    // Q4.28
    assign s4_mult = 32'(st2_s2) * 32'(st2_s2);
    assign s4_comb = 16'(s4_mult >>> 14);

    logic signed [15:0] st3_dot;
    logic signed [15:0] st3_nv;
    logic signed [15:0] st3_s4;
    logic signed [15:0] st3_ray_t;
    logic        [7:0]  st3_wave_blend;
    logic signed [15:0] st3_ray_dir_x;
    logic signed [15:0] st3_ray_dir_y;
    logic signed [15:0] st3_ray_dir_z;
    logic [3:0]         st3_mat_id;
    logic [1:0]         st3_coral_var;
    logic               st3_spec_valid;
    logic               st3_hit;
    logic        [8:0]  st3_ao;
    logic               st3_wake_valid;
    logic signed [15:0] st3_neg_along;
    logic signed [15:0] st3_edge_err;
    logic        [7:0]  st3_ring_a;
    logic               st3_in_shadow;
    logic               st3_underwater;
    logic [7:0]         st3_water_depth;

    logic               wake_valid_comb;
    logic signed [15:0] neg_along_comb, edge_err_comb;
    logic [7:0] ring_a_comb;
    always_comb begin
        logic signed [15:0] half_w;
        logic [7:0] r_fade, r_band;
        wake_valid_comb = (st2_along < 16'sh0000 && st2_along > -16'sh0200 && char_speed != 8'd0);
        neg_along_comb  = -st2_along;
        half_w          = ((char_speed >= 8'd140) ? 16'sh0024 : 16'sh0018) + (neg_along_comb >>> 2);
        edge_err_comb   = $signed(abs(st2_across - half_w));
        ring_a_comb = 8'd0;
        if (shockwave_r != 16'sh0000 && st2_ring_err < 16'sh0028) begin
            r_fade      = (shockwave_r >= 16'sh0280) ? 8'd0 : clamp((16'sh0280 - shockwave_r) >>> 2, 0, 255);
            r_band      = clamp((16'sh0028 - st2_ring_err) <<< 2, 0, 240);
            ring_a_comb = (r_fade < r_band) ? r_fade : r_band;
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st3_dot        <= 16'sh0000;
            st3_nv         <= 16'sh0000;
            st3_s4         <= 16'sh0000;
            st3_ray_t      <= 16'sh0000;
            st3_spec_valid <= 1'b0;
            st3_ao         <= 9'd0;
            st3_ray_dir_x  <= 16'sh0000;
            st3_ray_dir_y  <= 16'sh0000;
            st3_ray_dir_z  <= 16'sh0000;
            st3_mat_id     <= 4'd0;
            st3_wave_blend <= 8'd0;
            st3_hit        <= 1'b0;
            st3_wake_valid <= 1'b0;
            st3_neg_along  <= 16'sh0000;
            st3_edge_err   <= 16'sh0000;
            st3_ring_a     <= 8'd0;
            st3_in_shadow  <= 1'b0;
            st3_coral_var  <= 2'd0;
        end else begin
            st3_dot        <= st2_dot;
            st3_nv         <= st2_nv;
            st3_s4         <= st2_spec_valid ? s4_comb : 16'sh0000;
            st3_ray_t      <= st2_ray_t;
            st3_spec_valid <= st2_spec_valid;
            st3_ao         <= st2_ao;
            st3_ray_dir_x  <= st2_ray_dir_x;
            st3_ray_dir_y  <= st2_ray_dir_y;
            st3_ray_dir_z  <= st2_ray_dir_z;
            st3_mat_id     <= st2_mat_id;
            st3_wave_blend <= st2_wave_blend;
            st3_hit        <= st2_hit;
            st3_in_shadow  <= st2_in_shadow;
            st3_coral_var  <= st2_coral_var;
            st3_underwater <= st2_underwater;
            st3_water_depth <= st2_water_depth;
            st3_wake_valid <= wake_valid_comb;
            st3_neg_along  <= neg_along_comb;
            st3_edge_err   <= edge_err_comb;
            st3_ring_a     <= ring_a_comb;
        end
    end

    //
    // Stage 4
    // Specular S8 = S4^2 (Registered to decouple DSP from RGB pack)
    //

    logic signed [31:0] s8_mult;
    logic signed [15:0] s8_comb;
    logic signed [15:0] st4_dot;
    logic signed [15:0] st4_nv;
    logic signed [15:0] st4_s8;
    logic signed [15:0] st4_ray_t;
    logic        [7:0]  st4_wave_blend;
    logic signed [15:0] st4_ray_dir_x;
    logic signed [15:0] st4_ray_dir_y;
    logic signed [15:0] st4_ray_dir_z;
    logic [3:0]         st4_mat_id;
    logic [1:0]         st4_coral_var;
    logic               st4_spec_valid;
    logic               st4_hit;
    logic        [8:0]  st4_ao;
    logic        [7:0]  st4_wake_a;
    logic        [7:0]  st4_ring_a;
    logic               st4_in_shadow;
    logic               st4_underwater;
    logic [7:0]         st4_water_depth;

    logic [7:0] wake_a_s4;
    logic [7:0] st4_r_sky;
    always_comb begin
        logic [7:0] edge_a, len_a;
        wake_a_s4 = 8'd0;
        if (st3_wake_valid && st3_edge_err < 16'sh0028) begin
            edge_a    = clamp((16'sh0028 - st3_edge_err) <<< 2, 0, 220);
            len_a     = clamp((16'sh0200 - st3_neg_along) >>> 1, 0, 255);
            wake_a_s4 = (edge_a < len_a) ? edge_a : len_a;
        end
    end

    // Q4.28
    assign s8_mult = 32'(st3_s4) * 32'(st3_s4);
    assign s8_comb = 16'(s8_mult >>> 20);

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st4_dot        <= 16'sh0000;
            st4_nv         <= 16'sh0000;
            st4_s8         <= 16'sh0000;
            st4_ray_t      <= 16'sh0000;
            st4_spec_valid <= 1'b0;
            st4_ao         <= 9'd0;
            st4_ray_dir_x  <= 16'sh0000;
            st4_ray_dir_y  <= 16'sh0000;
            st4_ray_dir_z  <= 16'sh0000;
            st4_mat_id     <= 4'd0;
            st4_wave_blend <= 8'd0;
            st4_hit        <= 1'b0;
            st4_wake_a     <= 8'd0;
            st4_ring_a     <= 8'd0;
            st4_in_shadow  <= 1'b0;
            st4_coral_var  <= 2'd0;
            st4_r_sky      <= 8'd0;
        end else begin
            st4_dot        <= st3_dot;
            st4_nv         <= st3_nv;
            st4_s8         <= st3_spec_valid ? s8_comb : 16'sh0000;
            st4_ray_t      <= st3_ray_t;
            st4_spec_valid <= st3_spec_valid;
            st4_ao         <= st3_ao;
            st4_ray_dir_x  <= st3_ray_dir_x;
            st4_ray_dir_y  <= st3_ray_dir_y;
            st4_ray_dir_z  <= st3_ray_dir_z;
            st4_mat_id     <= st3_mat_id;
            st4_wave_blend <= st3_wave_blend;
            st4_hit        <= st3_hit;
            st4_in_shadow  <= st3_in_shadow;
            st4_underwater <= st3_underwater;
            st4_water_depth <= st3_water_depth;
            st4_wake_a     <= wake_a_s4;
            st4_ring_a     <= st3_ring_a;
            st4_coral_var  <= st3_coral_var;
            st4_r_sky      <= 8'((32'(st3_ray_dir_x) * 32'(st3_ray_dir_y)) >>> 7);
        end
    end

    //
    // Stage 5
    // Diffuse, Ambient, Specular Clamping & 24-bit RGB Pack
    //

    logic        [7:0]  specular;
    logic        [7:0]  t_wave; // diffuse factor
    logic        [7:0]  w_mix;
    logic        [7:0]  r_base, g_base, b_base;
    logic        [8:0]  r_sum, g_sum, b_sum;
    logic signed [8:0]  r_delta, g_delta, b_delta;
    logic        [7:0]  r_lit, g_lit, b_lit, r_shadow, g_shadow, b_shadow;
    logic        [7:0]  deep_r, deep_g, deep_b;
    logic        [7:0]  red, green, blue;
    logic        [7:0]  fresnel;
    logic        [7:0]  halo;
    logic        [23:0] blend_sky_color;
    logic        [23:0] horizon_color;
    logic        [23:0] cloud_blended_color;
    logic        [15:0] r_sky;
    logic        [7:0]  spiral_phase;
    logic        [7:0]  az;
    logic        [7:0]  far_h;
    logic        [7:0]  mid_h;
    logic               near_h;

    //
    // Stage 5A: Base Sky Gradient, Cloud/Cliff Coords, and Deep Water Albedo (1 multiply max)
    //
    logic [7:0]  s5a_r_base, s5a_g_base, s5a_b_base;
    logic [7:0]  s5a_cloud_a;
    logic [7:0]  s5a_far_h, s5a_mist_halo;
    logic        s5a_near_h;
    logic [7:0]  s5a_deep_r, s5a_deep_g, s5a_deep_b;
    logic [7:0]  s5a_sand_r, s5a_sand_g, s5a_sand_b;
    logic [7:0]  s5a_t_wave, s5a_specular;

    always_comb begin
        logic [7:0] sky_halo, fresnel_c, w_mix_c, stroke_v, taper_v, thresh_v, stroke_a, y_fade_a, mist_off;

        s5a_specular  = (st4_spec_valid) ? ((st4_s8 >= 16'sh0100) ? 8'd255 : ((st4_s8 > 16'sh0000) ? st4_s8[7:0] : 8'd0)) : 8'd0;
        s5a_t_wave    = st4_in_shadow ? (clamp(st4_dot, 0, 255) >> 2) : clamp(st4_dot, 0, 255);
        horizon_color = {8'd255, 8'd224, 8'd165};

        // Base sky gradient
        sky_halo   = clamp((st4_ray_dir_y - 16'sd2) <<< 2, 0, 255);
        s5a_r_base = lerp8(horizon_color[23:16], 8'd18,  sky_halo);
        s5a_g_base = lerp8(horizon_color[15:8],  8'd128, sky_halo);
        s5a_b_base = lerp8(horizon_color[7:0],   8'd225, sky_halo);

        // Cloud alpha
        spiral_phase = {st4_ray_dir_x[6:0], 1'b0} + st4_r_sky - {st4_ray_dir_y[6:0], 1'b0} + anim_slow8;
        s5a_cloud_a  = 8'd0;
        if (st4_ray_dir_y > 16'sh0020) begin
            logic [7:0] wisp_v, cloud_mix;
            stroke_v  = triangle(spiral_phase);
            wisp_v    = triangle({st4_ray_dir_x[5:0], 2'b0} + {st4_ray_dir_y[6:0], 1'b0} - (anim_slow8 >> 1));
            cloud_mix = (stroke_v >> 1) + (stroke_v >> 2) + (wisp_v >> 2);
            taper_v   = triangle(st4_ray_dir_x[7:0] + st4_ray_dir_y[7:0] + 8'd40);
            thresh_v  = 8'd92 - (taper_v >> 4);
            if (cloud_mix > thresh_v) begin
                stroke_a    = clamp($signed({8'd0, (cloud_mix - thresh_v)}) <<< 3, 0, 210);
                y_fade_a    = clamp((st4_ray_dir_y - 16'sh0020) <<< 2, 0, 210);
                s5a_cloud_a = (stroke_a < y_fade_a) ? stroke_a : y_fade_a;
            end
        end

        // Cliff rim & mist height
        az            = st4_ray_dir_x[8:1] ^ 8'h80;
        begin
            logic [7:0] far_m1, far_m2, mesa_raw, near_cap;
            far_m1     = triangle(st4_ray_dir_x[8:1] + 8'd24) >> 3;
            far_m2     = triangle({st4_ray_dir_x[6:0], 1'b0} + 8'd90) >> 4;
            s5a_far_h  = (st4_ray_dir_y >= 16'sh0000) ? (8'd4 + far_m1 + far_m2) : 8'd0;
            mesa_raw   = triangle((st4_ray_dir_x[8:1] ^ 8'h55) + 8'd60) >> 3;
            near_cap   = (mesa_raw > 8'd10) ? 8'd10 : mesa_raw;
            s5a_near_h = (st4_ray_dir_y >= 16'sh0000) && (st4_ray_dir_y < $signed({8'd0, near_cap}));
        end
        mist_off      = triangle(az + anim_slow8) >> 4;
        s5a_mist_halo = clamp((st4_ray_dir_y - $signed({8'd0, mist_off}) - 16'sd1) <<< 5, 0, 255);

        // Deep water color (Emerald-Jade translucent Sword of the Sea palette)
        fresnel_c  = 8'd255 - clamp(st4_nv, 0, 255);
        fresnel_c  = clamp(fresnel_c + (fresnel_c >> 1), 0, 255);
        w_mix_c    = clamp((s5a_t_wave >> 1) + (s5a_t_wave >> 2) + (fresnel_c >> 2), 0, 255);
        s5a_deep_r = lerp8(8'd6,  8'd38,  w_mix_c);
        s5a_deep_g = lerp8(8'd72, 8'd220, w_mix_c);
        s5a_deep_b = lerp8(8'd98, 8'd192, w_mix_c);

        s5a_sand_r = lerp8(8'd165, 8'd255, s5a_t_wave);
        s5a_sand_g = lerp8(8'd115, 8'd210, s5a_t_wave);
        s5a_sand_b = lerp8(8'd80,  8'd145, s5a_t_wave);
    end

    // Stage 5A -> 5B Pipeline Registers (breaks -17ns 30-level combinational chain)
    logic        st5a_hit, st5a_near_h;
    logic [3:0]         st5a_mat_id;
    logic [1:0]         st5a_coral_var;
    logic [7:0]  st5a_wave_blend, st5a_specular, st5a_t_wave;
    logic [7:0]  st5a_r_base, st5a_g_base, st5a_b_base;
    logic [7:0]  st5a_cloud_a, st5a_far_h, st5a_mist_halo, st5a_halo;
    logic [7:0]  st5a_deep_r, st5a_deep_g, st5a_deep_b;
    logic [7:0]  st5a_sand_r, st5a_sand_g, st5a_sand_b;
    logic [7:0]  st5a_vfx_a;
    logic [8:0]  st5a_ao;
    logic signed [15:0] st5a_dot, st5a_ray_dir_y, st5a_ray_t;
    logic        st5a_in_shadow;
    logic        st5a_underwater;
    logic [7:0]  st5a_water_depth;

    logic [7:0] s5a_wake_scaled;
    logic [7:0] s5a_vfx_a;
    assign s5a_wake_scaled = 8'((16'(st4_wake_a) * 16'(char_speed)) >> 8);
    assign s5a_vfx_a       = (s5a_wake_scaled > st4_ring_a) ? s5a_wake_scaled : st4_ring_a;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st5a_hit        <= 1'b0;
            st5a_near_h     <= 1'b0;
            st5a_mat_id     <= 4'd0;
            st5a_wave_blend <= 8'd0;
            st5a_specular   <= 8'd0;
            st5a_t_wave     <= 8'd0;
            st5a_r_base     <= 8'd0;
            st5a_g_base     <= 8'd0;
            st5a_b_base     <= 8'd0;
            st5a_cloud_a    <= 8'd0;
            st5a_far_h      <= 8'd0;
            st5a_mist_halo  <= 8'd0;
            st5a_halo       <= 8'd0;
            st5a_deep_r     <= 8'd0;
            st5a_deep_g     <= 8'd0;
            st5a_deep_b     <= 8'd0;
            st5a_sand_r     <= 8'd0;
            st5a_sand_g     <= 8'd0;
            st5a_sand_b     <= 8'd0;
            st5a_vfx_a      <= 8'd0;
            st5a_ao         <= 9'd0;
            st5a_dot        <= 16'sh0000;
            st5a_ray_dir_y  <= 16'sh0000;
            st5a_ray_t      <= 16'sh0000;
            st5a_in_shadow  <= 1'b0;
            st5a_coral_var <= 2'd0;
        end else begin
            st5a_hit        <= st4_hit;
            st5a_near_h     <= s5a_near_h;
            st5a_mat_id     <= st4_mat_id;
            st5a_wave_blend <= st4_wave_blend;
            st5a_specular   <= s5a_specular;
            st5a_t_wave     <= s5a_t_wave;
            st5a_r_base     <= s5a_r_base;
            st5a_g_base     <= s5a_g_base;
            st5a_b_base     <= s5a_b_base;
            st5a_cloud_a    <= s5a_cloud_a;
            st5a_far_h      <= s5a_far_h;
            st5a_mist_halo  <= s5a_mist_halo;
            st5a_halo       <= (st4_dot > 16'sh00E6) ? clamp((st4_dot - 16'sh00E6) <<< 4, 0, 235) : 8'd0;
            st5a_deep_r     <= s5a_deep_r;
            st5a_deep_g     <= s5a_deep_g;
            st5a_deep_b     <= s5a_deep_b;
            st5a_sand_r     <= s5a_sand_r;
            st5a_sand_g     <= s5a_sand_g;
            st5a_sand_b     <= s5a_sand_b;
            st5a_vfx_a      <= s5a_vfx_a;
            st5a_ao         <= st4_ao;
            st5a_dot        <= st4_dot;
            st5a_ray_dir_y  <= st4_ray_dir_y;
            st5a_ray_t      <= st4_ray_t;
            st5a_in_shadow  <= st4_in_shadow;
            st5a_coral_var <= st4_coral_var;
            st5a_underwater <= st4_underwater;
            st5a_water_depth <= st4_water_depth;
        end
    end

    //
    // Stage 5B: Final Sky Layering (Sun/Clouds/Cliffs) & Material Albedo (1 multiply max)
    //
    always_comb begin
        r_base   = st5a_r_base;
        g_base   = st5a_g_base;
        b_base   = st5a_b_base;
        r_lit    = 8'd0; g_lit    = 8'd0; b_lit    = 8'd0;
        r_shadow = 8'd0; g_shadow = 8'd0; b_shadow = 8'd0;
        halo     = 8'd0;

        if (st5a_hit == 1'b0) begin
            // Priority order: Cliffs/Obelisk > Crisp Sun > Soft Sun Aura > Paint-Stroke Clouds > Base Sky
            if (st5a_near_h) begin
                r_base = lerp8(8'd255, 8'd178, st5a_mist_halo);
                g_base = lerp8(8'd224, 8'd114, st5a_mist_halo);
                b_base = lerp8(8'd165, 8'd88,  st5a_mist_halo);
            end else if (st5a_ray_dir_y >= 16'sh0000 && st5a_ray_dir_y < $signed({8'd0, st5a_far_h})) begin
                r_base = lerp8(8'd255, 8'd156, st5a_mist_halo);
                g_base = lerp8(8'd224, 8'd142, st5a_mist_halo);
                b_base = lerp8(8'd165, 8'd148, st5a_mist_halo);
            end else if (st5a_dot > 16'sh00F4) begin
                r_base = 8'd255;
                g_base = 8'd252;
                b_base = 8'd235;
            end else if (st5a_dot > 16'sh00E6) begin
                r_base = lerp8(st5a_r_base, 8'd255, st5a_halo);
                g_base = lerp8(st5a_g_base, 8'd238, st5a_halo);
                b_base = lerp8(st5a_b_base, 8'd188, st5a_halo);
            end else if (st5a_cloud_a != 8'd0) begin
                r_base = lerp8(st5a_r_base, 8'd250, st5a_cloud_a);
                g_base = lerp8(st5a_g_base, 8'd252, st5a_cloud_a);
                b_base = lerp8(st5a_b_base, 8'd255, st5a_cloud_a);
            end
        end else begin
            // Check if underwater - when st5_underwater is 1'b1, override material handling for specific materials
            if (st5a_underwater == 1'b1) begin
                // Keep normal hemisphere lighting, shadows, and AO for whatever underwater object was hit (seabed MAT_SAND, MAT_CORAL, MAT_FISH, MAT_MONUMENT)
                case (st5a_mat_id)
                    4'd1: begin // Water: translucent sunlit sand-gold shallows -> emerald-turquoise deep
                        if (st5a_vfx_a != 8'd0) begin
                            r_base = lerp8(st5a_deep_r, 8'd238, st5a_vfx_a);
                            g_base = lerp8(st5a_deep_g, 8'd255, st5a_vfx_a);
                            b_base = lerp8(st5a_deep_b, 8'd252, st5a_vfx_a);
                        end else begin
                            r_base = lerp8(8'd228, st5a_deep_r, st5a_wave_blend);
                            g_base = lerp8(8'd206, st5a_deep_g, st5a_wave_blend);
                            b_base = lerp8(8'd148, st5a_deep_b, st5a_wave_blend);
                        end
                    end
                    4'd3: begin // Submerged seabed (Cool sunlit aqua-sand so it never turns muddy brown)
                        r_base = lerp8(8'd42,  8'd118, st5a_t_wave);
                        g_base = lerp8(8'd132, 8'd212, st5a_t_wave);
                        b_base = lerp8(8'd128, 8'd194, st5a_t_wave);
                    end
                    4'd7: begin // MAT_CORAL
                        r_base = 8'd58;
                        g_base = 8'd28;
                        b_base = 8'd76;
                        case (st5a_coral_var)
                            2'd0: begin
                                r_base = lerp8(r_base, 8'd245, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd92, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd138, st5a_t_wave);
                            end
                            2'd1: begin
                                r_base = lerp8(r_base, 8'd215, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd88, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd225, st5a_t_wave);
                            end
                            2'd2: begin
                                r_base = lerp8(r_base, 8'd252, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd138, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd68, st5a_t_wave);
                            end
                            default: begin
                                r_base = lerp8(r_base, 8'd88, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd228, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd198, st5a_t_wave);
                            end
                        endcase
                    end
                    default: begin
                        // For other underwater materials (MAT_FISH, MAT_MONUMENT), keep original lighting
                        r_base = st5a_r_base;
                        g_base = st5a_g_base;
                        b_base = st5a_b_base;
                    end
                endcase
            end else begin
                // Original material handling when not underwater
                case (st5a_mat_id)
                    4'd1: begin // Water: translucent sunlit sand-gold shallows -> emerald-turquoise deep
                        if (st5a_vfx_a != 8'd0) begin
                            r_base = lerp8(st5a_deep_r, 8'd238, st5a_vfx_a);
                            g_base = lerp8(st5a_deep_g, 8'd255, st5a_vfx_a);
                            b_base = lerp8(st5a_deep_b, 8'd252, st5a_vfx_a);
                        end else begin
                            r_base = lerp8(8'd228, st5a_deep_r, st5a_wave_blend);
                            g_base = lerp8(8'd206, st5a_deep_g, st5a_wave_blend);
                            b_base = lerp8(8'd148, st5a_deep_b, st5a_wave_blend);
                        end
                    end
                    4'd2: begin
                        r_base = 8'd240;
                        g_base = 8'd252;
                        b_base = 8'd248;
                    end
                    4'd3: begin // Sand (Warm sunlit gold -> amber-terracotta shadow)
                        r_base = lerp8(st5a_sand_r, 8'd255, st5a_vfx_a);
                        g_base = lerp8(st5a_sand_g, 8'd232, st5a_vfx_a);
                        b_base = lerp8(st5a_sand_b, 8'd178, st5a_vfx_a);
                    end
                    4'd4: begin
                        if (char_speed >= 8'd168) begin
                            r_base = lerp8(8'd150, 8'd255, st5a_t_wave);
                            g_base = lerp8(8'd24,  8'd64,  st5a_t_wave);
                            b_base = lerp8(8'd28,  8'd68,  st5a_t_wave);
                        end else begin
                            r_base = lerp8(8'd115, 8'd228, st5a_t_wave);
                            g_base = lerp8(8'd10,  8'd22,  st5a_t_wave);
                            b_base = lerp8(8'd14,  8'd26,  st5a_t_wave);
                        end
                    end
                    4'd5: begin
                        r_base = lerp8(8'd118, 8'd232, st5a_t_wave);
                        g_base = lerp8(8'd76,  8'd186, st5a_t_wave);
                        b_base = lerp8(8'd58,  8'd134, st5a_t_wave);
                    end
                    4'd6: begin // MAT_CARVED_ROCK
                        r_base = lerp8(8'd78,  8'd210, st5a_t_wave);
                        g_base = lerp8(8'd34,  8'd112, st5a_t_wave);
                        b_base = lerp8(8'd24,  8'd62,  st5a_t_wave);
                    end
                    4'd7: begin // MAT_CORAL
                        r_base = 8'd58;
                        g_base = 8'd28;
                        b_base = 8'd76;
                        case (st5a_coral_var)
                            2'd0: begin
                                r_base = lerp8(r_base, 8'd245, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd92, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd138, st5a_t_wave);
                            end
                            2'd1: begin
                                r_base = lerp8(r_base, 8'd215, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd88, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd225, st5a_t_wave);
                            end
                            2'd2: begin
                                r_base = lerp8(r_base, 8'd252, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd138, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd68, st5a_t_wave);
                            end
                            default: begin
                                r_base = lerp8(r_base, 8'd88, st5a_t_wave);
                                g_base = lerp8(g_base, 8'd228, st5a_t_wave);
                                b_base = lerp8(b_base, 8'd198, st5a_t_wave);
                            end
                        endcase
                    end
                    4'd8: begin
                        r_base = lerp8(8'd185, 8'd255, st5a_t_wave);
                        g_base = lerp8(8'd85,  8'd215, st5a_t_wave);
                        b_base = lerp8(8'd22,  8'd65,  st5a_t_wave);
                    end
                    4'd9: begin
                        r_base = 8'd165;
                        g_base = 8'd255;
                        b_base = 8'd235;
                    end
                    4'd10: begin
                        r_base = 8'd96 + {2'd0, st5a_t_wave[7:2]};
                        g_base = 8'd96 + {2'd0, st5a_t_wave[7:2]};
                        b_base = 8'd100 + {2'd0, st5a_t_wave[7:2]};
                    end
                    default: begin
                        r_base = 8'd0;
                        g_base = 8'd0;
                        b_base = 8'd0;
                    end
                endcase
            end
        end
    end

    //
    // Stage 5B -> Stage 6: Register Base Color + Specular + AO before AO Multiply-Add
    //
    logic       st5_hit;
    logic [7:0] st5_r_base, st5_g_base, st5_b_base, st5_specular;
    logic [8:0] st5_ao;
    logic signed [15:0] st5_ray_t;
    logic       st5_in_shadow;
    logic       st5_underwater;
    logic [3:0] st5_mat_id;
    logic [7:0] st5_water_depth;
    logic signed [15:0] st5_ray_dir_y;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st5_r_base   <= 8'd0;
            st5_g_base   <= 8'd0;
            st5_b_base   <= 8'd0;
            st5_specular <= 8'd0;
            st5_ao       <= 9'd0;
            st5_hit      <= 1'b0;
            st5_ray_t    <= 16'sh0000;
            st5_in_shadow  <= 1'b0;
            st5_underwater <= 1'b0;
            st5_mat_id     <= 4'd0;
            st5_water_depth <= 8'd0;
            st5_ray_dir_y   <= 16'sh0000;
        end else begin
            st5_r_base   <= r_base;
            st5_g_base   <= g_base;
            st5_b_base   <= b_base;
            st5_specular <= st5a_in_shadow ? 8'd0 :
                (st5a_mat_id == 4'd1) ? st5a_specular :
                (st5a_mat_id == 4'd3) ? (st5a_specular >> 3) :
                (st5a_mat_id == 4'd7) ? (st5a_specular >> 2) : st5a_specular;
            st5_ao       <= (st5a_mat_id == 4'd1 || st5a_mat_id == 4'd2) ? 9'd255 : st5a_ao;
            st5_hit      <= st5a_hit;
            st5_ray_t    <= st5a_ray_t;
            st5_in_shadow  <= st5a_in_shadow;
            st5_underwater <= st5a_underwater;
            st5_mat_id     <= st5a_mat_id;
            st5_water_depth <= st5a_water_depth;
            st5_ray_dir_y   <= st5a_ray_dir_y;
        end
    end

    //
    // Stage 6 (Combinational): AO Modulation + Specular Add & Clamp
    //

    localparam FOG_START = 16'sh1400;
    localparam FOG_END   = 16'sh5400;

    logic [7:0] r_final, g_final, b_final;
    logic [7:0] fog;
    logic [7:0] diffuse;

    // Stage 6A (Combinational): AO Modulation + Specular Add & Clamp + Fog Factor
    logic signed [7:0] wgx_pipe [0:7], wgz_pipe [0:7];
    logic [1:0] wfoam_pipe [0:7];
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            for (int i = 0; i < 8; i++) begin
                wgx_pipe[i] <= 8'sd0;
                wgz_pipe[i] <= 8'sd0;
                wfoam_pipe[i] <= 2'd0;
            end
        end else begin
            wgx_pipe[0] <= water_gx;
            wgz_pipe[0] <= water_gz;
            wfoam_pipe[0] <= water_foam;
            for (int i = 1; i < 8; i++) begin
                wgx_pipe[i] <= wgx_pipe[i-1];
                wgz_pipe[i] <= wgz_pipe[i-1];
                wfoam_pipe[i] <= wfoam_pipe[i-1];
            end
        end
    end

    logic [7:0] uw_alpha_6a;
    logic signed [15:0] surf_sheen_6a, surf_glint_6a;
    always_comb begin
        logic [7:0] grazing_fresnel_6a;
        logic signed [15:0] surf_slope_6a;
        fog = (st5_ray_t <= FOG_START) ? 8'd0 : (st5_ray_t >= FOG_END) ? 8'd255 : $unsigned(8'((st5_ray_t - FOG_START) >>> 6));
        grazing_fresnel_6a = 8'd255 - clamp($signed(abs(st5_ray_dir_y)), 0, 255);
        uw_alpha_6a = clamp(16'sd64 + 16'(st5_water_depth >> 1) + 16'(grazing_fresnel_6a >> 2), 0, 235);
        surf_slope_6a = (st5_mat_id == 4'd3) ? ($signed({{8{wgx_pipe[6][7]}}, wgx_pipe[6]}) + $signed({{8{wgz_pipe[6][7]}}, wgz_pipe[6]})) : 16'sd0;
        surf_sheen_6a = (surf_slope_6a > 16'sd0) ? surf_slope_6a : 16'sd0;
        surf_glint_6a = (surf_slope_6a > 16'sd64) ? ((surf_slope_6a - 16'sd64) <<< 1) : 16'sd0;
        if (surf_glint_6a > 16'sd96) surf_glint_6a = 16'sd96;

        r_sum = 9'((17'(st5_r_base) * 17'(st5_ao)) >> 8) + 9'(st5_specular);
        g_sum = 9'((17'(st5_g_base) * 17'(st5_ao)) >> 8) + 9'(st5_specular);
        b_sum = 9'((17'(st5_b_base) * 17'(st5_ao)) >> 8) + 9'(st5_specular);

        red   = (r_sum > 9'd255) ? 8'd255 : r_sum[7:0];
        green = (g_sum > 9'd255) ? 8'd255 : g_sum[7:0];
        blue  = (b_sum > 9'd255) ? 8'd255 : b_sum[7:0];
    end

    logic       st6a_hit, st6a_underwater, st6a_in_shadow;
    logic [7:0] st6a_red, st6a_green, st6a_blue, st6a_fog, st6a_uw_alpha;
    logic [3:0] st6a_mat_id;
    logic signed [15:0] st6a_surf_sheen, st6a_surf_glint;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st6a_hit         <= 1'b0;
            st6a_red         <= 8'd0;
            st6a_green       <= 8'd0;
            st6a_blue        <= 8'd0;
            st6a_fog         <= 8'd0;
            st6a_underwater  <= 1'b0;
            st6a_mat_id      <= 4'd0;
            st6a_uw_alpha    <= 8'd0;
            st6a_in_shadow   <= 1'b0;
            st6a_surf_sheen  <= 16'sd0;
            st6a_surf_glint  <= 16'sd0;
        end else begin
            st6a_hit         <= st5_hit;
            st6a_red         <= (st5_hit == 1'b0) ? st5_r_base : red;
            st6a_green       <= (st5_hit == 1'b0) ? st5_g_base : green;
            st6a_blue        <= (st5_hit == 1'b0) ? st5_b_base : blue;
            st6a_fog         <= fog;
            st6a_underwater  <= st5_underwater;
            st6a_mat_id      <= st5_mat_id;
            st6a_uw_alpha    <= uw_alpha_6a;
            st6a_in_shadow   <= st5_in_shadow;
            st6a_surf_sheen  <= surf_sheen_6a;
            st6a_surf_glint  <= surf_glint_6a;
        end
    end

    logic [7:0] red_6b, green_6b, blue_6b;
    always_comb begin
        logic [7:0] underwater_r, underwater_g, underwater_b;
        logic signed [15:0] surf_slope, surf_sheen, surf_glint;

        red_6b   = st6a_red;
        green_6b = st6a_green;
        blue_6b  = st6a_blue;

        if (st6a_hit && st6a_underwater) begin
            underwater_r = st6a_uw_alpha[7] ? (st6a_uw_alpha[6] ? ((st6a_red >> 2) + 8'd8) : ((st6a_red >> 1) + 8'd5)) : ((st6a_red >> 1) + (st6a_red >> 2) + 8'd3);
            underwater_g = st6a_uw_alpha[7] ? (st6a_uw_alpha[6] ? ((st6a_green >> 2) + 8'd99) : ((st6a_green >> 1) + 8'd66)) : ((st6a_green >> 1) + (st6a_green >> 2) + 8'd33);
            underwater_b = st6a_uw_alpha[7] ? (st6a_uw_alpha[6] ? ((st6a_blue >> 2) + 8'd76) : ((st6a_blue >> 1) + 8'd51)) : ((st6a_blue >> 1) + (st6a_blue >> 2) + 8'd25);

            red_6b   = clamp($signed({8'd0, underwater_r}) + (st6a_surf_sheen >>> 3) + st6a_surf_glint, 0, 255);
            green_6b = clamp($signed({8'd0, underwater_g}) + (st6a_surf_sheen >>> 2) + st6a_surf_glint, 0, 255);
            blue_6b  = clamp($signed({8'd0, underwater_b}) + (st6a_surf_sheen >>> 3) + st6a_surf_glint, 0, 255);
            case (wfoam_pipe[7])
                2'd1: begin
                    red_6b   = 8'(({2'd0, red_6b}   + {1'd0, red_6b,   1'b0} + 10'd240) >> 2);
                    green_6b = 8'(({2'd0, green_6b} + {1'd0, green_6b, 1'b0} + 10'd252) >> 2);
                    blue_6b  = 8'(({2'd0, blue_6b}  + {1'd0, blue_6b,  1'b0} + 10'd248) >> 2);
                end
                2'd2: begin
                    red_6b   = 8'(({1'd0, red_6b}   + 9'd244) >> 1);
                    green_6b = 8'(({1'd0, green_6b} + 9'd254) >> 1);
                    blue_6b  = 8'(({1'd0, blue_6b}  + 9'd250) >> 1);
                end
                2'd3: begin
                    red_6b   = 8'(({2'd0, red_6b}   + 10'd750) >> 2);
                    green_6b = 8'(({2'd0, green_6b} + 10'd765) >> 2);
                    blue_6b  = 8'(({2'd0, blue_6b}  + 10'd756) >> 2);
                end
                default: begin end
            endcase
        end
    end

    // Stage 6B: Register AO-lit + Underwater-blended RGB + Fog Factor before Stage 7 Fog Lerp
    logic       st6_hit;
    logic [7:0] st6_red, st6_green, st6_blue, st6_fog;
    logic       st6_in_shadow;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st6_hit   <= 1'b0;
            st6_red   <= 8'd0;
            st6_green <= 8'd0;
            st6_blue  <= 8'd0;
            st6_fog   <= 8'd0;
            st6_in_shadow  <= 1'b0;
        end else begin
            st6_hit   <= st6a_hit;
            st6_red   <= red_6b;
            st6_green <= green_6b;
            st6_blue  <= blue_6b;
            st6_fog   <= st6a_fog;
            st6_in_shadow  <= st6a_in_shadow;
        end
    end

    // Stage 7 (Combinational): Atmospheric Horizon Fog Blending & RGB565 Pack
    always_comb begin
        if (st6_hit == 1'b0) begin
            r_final = st6_red;
            g_final = st6_green;
            b_final = st6_blue;
        end else begin
            r_final = lerp8(st6_red,   8'd255, st6_fog);
            g_final = lerp8(st6_green, 8'd224, st6_fog);
            b_final = lerp8(st6_blue,  8'd165, st6_fog);
        end

        // Combinational Debug Color Encode
        dbg_r = 8'd0; 
        dbg_g = 8'd0; 
        dbg_b = 8'd0;
        dbg_s = steps[5:0];
        dbg_ramp = {steps[3:0], 4'd0};
        
        abs_nx = norm_x[15] ? (~norm_x + 16'd1) : norm_x;
        abs_ny = norm_y[15] ? (~norm_y + 16'd1) : norm_y;
        abs_nz = norm_z[15] ? (~norm_z + 16'd1) : norm_z;

        if (debug_view_mode == 2'd1) begin // step-count heatmap
            if (steps >= 7'd63) begin
                dbg_r = 8'd255;
                dbg_g = 8'd0;
                dbg_b = 8'd0;
            end else begin
                case (dbg_s[5:4])
                    2'd0: begin
                        dbg_r = 8'd0;
                        dbg_g = dbg_ramp;
                        dbg_b = 8'd255;
                    end
                    2'd1: begin
                        dbg_r = 8'd0;
                        dbg_g = 8'd255;
                        dbg_b = ~dbg_ramp;
                    end
                    2'd2: begin
                        dbg_r = dbg_ramp;
                        dbg_g = 8'd255;
                        dbg_b = 8'd0;
                    end
                    2'd3: begin
                        dbg_r = 8'd255;
                        dbg_g = ~dbg_ramp;
                        dbg_b = 8'd0;
                    end
                endcase
            end
        end else if (debug_view_mode == 2'd2) begin // normal map |N|
            if (hit) begin
                dbg_r = (abs_nx >= 16'd256) ? 8'd255 : abs_nx[7:0];
                dbg_g = (abs_ny >= 16'd256) ? 8'd255 : abs_ny[7:0];
                dbg_b = (abs_nz >= 16'd256) ? 8'd255 : abs_nz[7:0];
            end else begin
                dbg_r = 8'd0;
                dbg_g = 8'd0;
                dbg_b = 8'd0;
            end
        end
        
        // Pack debug color into RGB565
        dbg_rgb565_in = {dbg_r[7:3], dbg_g[7:2], dbg_b[7:3]};
        
        if (debug_view_mode != 2'd0)
            shaded_output = st0_dbg_rgb565_pipe[8];
        else
            shaded_output = {r_final[7:3], g_final[7:2], b_final[7:3]};
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            for (int i = 0; i < 9; i = i + 1) begin
                st0_dbg_rgb565_pipe[i] <= 16'd0;
            end
        end else begin
            st0_dbg_rgb565_pipe[0] <= dbg_rgb565_in;
            for (int i = 1; i < 9; i = i + 1) begin
                st0_dbg_rgb565_pipe[i] <= st0_dbg_rgb565_pipe[i-1];
            end
        end
    end

endmodule
