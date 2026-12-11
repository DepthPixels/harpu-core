`timescale 1ns / 1ps

module sdf_scene(
    input  logic clk,
    input  logic reset, // Async high reset
    input  logic underwater_pass,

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
    input  logic        [8:0]  wave_phase,
    input  logic        [2:0]  crest_h0,
    input  logic        [2:0]  crest_h1,
    input  logic        [2:0]  crest_h2,
    input  logic        [3:0]  wave_ext = 4'd0,
    input  logic        [1:0]  wave_ext_id = 2'd3,
    input  logic signed [15:0] ramp_x = 16'sd0,
    input  logic signed [15:0] ramp_z = 16'sd0,
    input  logic        [7:0]  ramp_h = 8'd0,
    input  logic        [2:0]  ramp_dir = 3'd2,
    input  logic signed [15:0] arc_x = 16'sd0,
    input  logic signed [15:0] arc_z = 16'sd0,
    input  logic        [7:0]  arc_depth = 8'd0,
    input  logic        [2:0]  arc_dir = 3'd2,
    input  logic signed [15:0] water_radius,
    input  logic signed [15:0] char_x,
    input  logic signed [15:0] char_y,
    input  logic signed [15:0] char_z,
    input  logic        [7:0]  char_yaw,
    input  logic signed [7:0] char_pitch = 8'sd0,
    input  logic signed [7:0] char_roll = 8'sd0,
    input  logic        [7:0]  mon_rise,
    input  logic        [7:0]  mon_wet,
    input  logic        [7:0]  orb_r = 8'd96,
    input  logic               relic_en = 1'b1,
    input  logic signed [15:0] relic_x = 16'sd0,
    input  logic signed [15:0] relic_y = 16'sh0300,
    input  logic signed [15:0] relic_z = 16'sh1400,
    input  logic        [3:0]  gates_cleared = 4'd0,
    input  logic        [7:0]  p_carve_en,
    input  logic signed [15:0] p_carve_x [0:7],
    input  logic signed [15:0] p_carve_y [0:7],
    input  logic signed [15:0] p_carve_z [0:7],
    output logic        [11:0] bin_bram_addr,
    input  logic        [31:0] bin_bram_dout,
    input  logic               prim_wr_en,
    input  logic        [5:0]  prim_wr_addr,
    input  logic        [63:0] prim_wr_data,

    input  logic        [3:0]  ray_tag_in,
    (* max_fanout = 16 *) output logic [3:0] ray_tag_out,
    output logic signed [15:0] pos_x_out, pos_y_out, pos_z_out,
    output logic               is_ground_hit,

    (* max_fanout = 16 *) output logic signed [15:0] dist_out,
    output logic signed [15:0] grad_x_out,
    output logic signed [15:0] grad_y_out,
    output logic signed [15:0] grad_z_out,
    output logic        [3:0]  mat_id_out,
    output logic        [7:0]  wave_blend_out,
    output logic        [1:0]  water_foam_out,
    output logic               out_valid,

    // Part B - Loose-Following 3-Fish School SDF
    input logic signed [15:0] fish_x = 16'sd0,
    input logic signed [15:0] fish_z = 16'sd0,
    input logic [7:0] fish_yaw = 8'd0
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
    function automatic logic signed [15:0] abs(input logic signed [15:0] val);
        logic signed [15:0] temp;
        temp = (val < 16'sh0000) ? -val : val;
        return temp;
    endfunction


    // Represents a 1 radius sphere at (0, 0, 0)
    localparam logic signed [15:0] center_x = 16'sh0000;
    localparam logic signed [15:0] center_y = 16'sh0000;
    localparam logic signed [15:0] center_z = 16'sh0000;
    localparam logic signed [15:0] radius   = 16'sh0100;

    // 15-stage position shift registers (aligned with registered Cycle 15 output)
    logic signed [15:0] pos_x [0:14];
    logic signed [15:0] pos_y [0:14];
    logic signed [15:0] pos_z [0:14];
    logic signed [15:0] r_sin_x_comb, r_sin_y_comb, r_sin_z_comb, r_sin_x2_comb, r_sin_y2_comb, r_sin_z2_comb;
    logic signed [15:0] r_cos_x_comb, r_cos_y_comb, r_cos_z_comb, r_cos_x2_comb, r_cos_y2_comb, r_cos_z2_comb;
    logic signed [15:0] r_sin_x, r_sin_y, r_sin_z, r_sin_x2, r_sin_y2, r_sin_z2;
    logic signed [15:0] r_cos_x, r_cos_y, r_cos_z, r_cos_x2, r_cos_y2, r_cos_z2 ;
    logic [7:0] gx, gy, gz, gx2, gy2, gz2;

    // 13-stage carve_en shift register to align with square root outputs
    logic carve_en_pipe [0:11];
    logic cur_carve_en;
    assign cur_carve_en = carve_en_pipe[11];
    
    logic [7:0] anim_slow8;

    // 12-stage underwater_pass shift register (uw_pipe); pipe[0] is same-ray as pos_*[0] (stage 1)
    logic underwater_pass_pipe [0:11];
    logic cur_underwater_pass;
    assign cur_underwater_pass = underwater_pass_pipe[0]; // Same-ray as pos_y[0] (stage 1)

    //
    // Surfer Character SDF Pipeline (Cycle 0 -> Cycle 4 -> 10-stage shift to Cycle 14)
    //
    logic signed [15:0] sin_char_yaw_comb, cos_char_yaw_comb;
    logic signed [15:0] r_sin_char_yaw, r_cos_char_yaw;
    logic signed [15:0] r_ch_dx, r_ch_dy, r_ch_dz;
    logic signed [15:0] r_ch_lx, r_ch_ly, r_ch_lz;
    logic signed [15:0] r_ch_lx_d1, r_ch_ly_tilt, r_ch_lz_d1;
    logic signed [15:0] d_sword_c2, rho_xz_c2, dy_c_c2;
    logic signed [15:0] r_d_sword, r_rho_xz, r_dy_c;
    logic [3:0] coke_mat_c2, r_coke_mat;
    logic signed [15:0] d_char_c3;
    logic signed [15:0] d_char_pipe [0:10];
    logic        [3:0]  char_mat_pipe [0:10];

    lut_sincos char_sincos_inst (
        .theta  (char_yaw),
        .sin_out(sin_char_yaw_comb),
        .cos_out(cos_char_yaw_comb)
    );

    logic signed [15:0] sin_fish_yaw_comb, cos_fish_yaw_comb;

    lut_sincos fish_sincos_inst (
        .theta  (fish_yaw),
        .sin_out(sin_fish_yaw_comb),
        .cos_out(cos_fish_yaw_comb)
    );

    logic signed [15:0] fish_orb_sin_comb, fish_orb_cos_comb;

    lut_sincos fish_orbit_sincos (
        .theta  (anim_slow8),
        .sin_out(fish_orb_sin_comb),
        .cos_out(fish_orb_cos_comb)
    );

    // Cycle 2: Hover-Sword box + capsule XZ octagonal norm & Y-clamp (registered at Cycle 3)
    always_comb begin : SURFER_SDF_C2
        logic signed [15:0] sb_x, sb_y, sb_z, sb_w;
        logic signed [15:0] cy_rel, cy_cl, ax_c, az_c;
        logic signed [15:0] m1, m2;

        sb_w = (r_ch_lz_d1 > 16'sh0010) ? (16'sh0022 - (r_ch_lz_d1 >>> 2)) : 16'sh001F;
        if (sb_w < 16'sh0006) sb_w = 16'sh0006;
        sb_x = abs(r_ch_lx_d1) - sb_w;
        sb_y = abs(r_ch_ly_tilt) - 16'sh0008;
        sb_z = abs(r_ch_lz_d1) - 16'sh0073;
        d_sword_c2 = max3(sb_x, sb_y, sb_z);

        // Cloaked Surfer Capsule: r = 0.12 (0x001F), half-height = 0.175 (0x002D), center y = +0.22 (0x0038)
        cy_rel  = r_ch_ly_tilt - 16'sh0038;
        cy_cl   = clamp(cy_rel, -16'sh002D, 16'sh002D);
        dy_c_c2 = abs(cy_rel - cy_cl);
        if (abs(cy_rel) > 16'sh0026)
            coke_mat_c2 = 4'd10;
        else if (abs(cy_rel) < 16'sh0007)
            coke_mat_c2 = 4'd2;
        else
            coke_mat_c2 = 4'd4;
        ax_c    = abs(r_ch_lx_d1);
        az_c    = abs(r_ch_lz_d1);

        m1        = max2(ax_c, az_c);
        m2        = min2(ax_c, az_c);
        rho_xz_c2 = m1 + (m2 >>> 2) + (m2 >>> 3);
    end

    // Cycle 3: Capsule final norm + union + Q6.10 saturation clamp (registered into d_char_pipe[0] at Cycle 4)
    always_comb begin : SURFER_SDF_C3
        logic signed [15:0] m3, m4, d_body, d_min, d_sat;

        m3     = max2(r_rho_xz, r_dy_c);
        m4     = min2(r_rho_xz, r_dy_c);
        d_body = m3 + (m4 >>> 2) + (m4 >>> 3) - 16'sh001F;
        d_min  = (r_d_sword <= d_body) ? r_d_sword : d_body;
        d_sat  = (d_min > 16'sh1FFF) ? 16'sh1FFF : ((d_min < -16'sh2000) ? -16'sh2000 : d_min);
        d_char_c3 = d_sat <<< 2; // Q8.8 -> Q6.10 saturated
    end

    always_ff @(posedge clk or posedge reset) begin : SURFER_SDF_PIPE
        if (reset) begin
            r_sin_char_yaw <= 16'sh0000;
            r_cos_char_yaw <= 16'sh0100;
            r_ch_dx        <= 16'sh0000;
            r_ch_dy        <= 16'sh0000;
            r_ch_dz        <= 16'sh0000;
            r_ch_lx        <= 16'sh0000;
            r_ch_ly        <= 16'sh0000;
            r_ch_lz        <= 16'sh0000;
            r_d_sword      <= 16'sh1FFF;
            r_rho_xz       <= 16'sh1FFF;
            r_dy_c         <= 16'sh0000;
            r_coke_mat     <= 4'd4;
            // Cycle 3 registers for tilt computation
            r_ch_ly_tilt   <= 16'sh0000;
            r_ch_lx_d1     <= 16'sh0000;
            r_ch_lz_d1     <= 16'sh0000;
            for (int i = 0; i < 10; i++) begin
                d_char_pipe[i]   <= 16'sh7FFF;
                char_mat_pipe[i] <= 3'd4;
            end
        end else begin
            // Cycle 1: register relative position & yaw sin/cos
            r_sin_char_yaw <= sin_char_yaw_comb;
            r_cos_char_yaw <= cos_char_yaw_comb;
            r_ch_dx        <= pos_x_in - char_x;
            r_ch_dy        <= pos_y_in - char_y;
            r_ch_dz        <= pos_z_in - char_z;

            // Cycle 2: rotate into surfer local space
            r_ch_lx <= 16'((32'(r_ch_dx) * 32'(r_cos_char_yaw) - 32'(r_ch_dz) * 32'(r_sin_char_yaw)) >>> 8);
            r_ch_ly <= r_ch_dy;
            r_ch_lz <= 16'((32'(r_ch_dx) * 32'(r_sin_char_yaw) + 32'(r_ch_dz) * 32'(r_cos_char_yaw)) >>> 8);

            // Cycle 3: register intermediate sword & capsule norms and perform tilt computation
            r_d_sword <= d_sword_c2;
            r_rho_xz  <= rho_xz_c2;
            r_dy_c    <= dy_c_c2;
            r_coke_mat <= coke_mat_c2;
            
            // Dedicated Cycle 3 register stage for tilt computation
            r_ch_ly_tilt <= r_ch_ly - 16'((32'(r_ch_lz) * 32'(char_pitch) + 32'(r_ch_lx) * 32'(char_roll)) >>> 7);
            r_ch_lx_d1 <= r_ch_lx;
            r_ch_lz_d1 <= r_ch_lz;

            // Cycle 4 -> Cycle 13: 9-stage shift aligned with d_ground_pipe[6]
            d_char_pipe[0]   <= d_char_c3;
            char_mat_pipe[0] <= (r_d_sword <= (max2(r_rho_xz, r_dy_c) + (min2(r_rho_xz, r_dy_c) >>> 2) + (min2(r_rho_xz, r_dy_c) >>> 3) - 16'sh001F)) ? 4'd9 : r_coke_mat;
            for (int i = 1; i < 10; i++) begin
                d_char_pipe[i]   <= d_char_pipe[i-1];
                char_mat_pipe[i] <= char_mat_pipe[i-1];
            end
        end
    end

    logic signed [15:0] r_mon_dx, r_mon_dy, r_mon_dz;
    logic signed [15:0] r_mon_lx, r_mon_ly, r_mon_lz;
    logic signed [15:0] d_mon_c2, d_mon_pipe [0:10];
    logic signed [15:0] r_pil_dx, r_pil_dy, r_pil_dz;
    logic signed [15:0] pil_d1_c1, pil_d2_c1, r_pil_d1_c2, r_pil_d2_c2;
    logic signed [15:0] d_pil_c2, d_pil_pipe [0:9];
    logic signed [15:0] r_orb_ax, r_orb_ay, r_orb_az;
    logic signed [15:0] d_orb_c1, d_orb_pipe [0:12];
    logic signed [15:0] orb_m1_c1, orb_m2_c1, orb_m3_c1;
    logic signed [15:0] r_orb_m1, r_orb_m2, r_orb_m3;
    logic signed [15:0] d_orb_c2;
    logic signed [15:0] r_rel_ax, r_rel_ay, r_rel_az;
    logic signed [15:0] d_rel_c1, d_rel_pipe [0:12];
    logic signed [15:0] r_sh2_dx, r_sh2_dy, r_sh2_dz, r_sh2_ax, r_sh2_az;
    logic signed [15:0] r_sh3_dx, r_sh3_dy, r_sh3_dz;
    logic signed [15:0] sh2_arch_c1, d_orb2_c1, d_orb3_c1, sh3_ring_r_c1, sh3_az_c1, hp_pil_c1;
    logic               sh23_box_c1;
    logic signed [15:0] r_sh2_arch_c2, r_d_orb2_c2, r_d_orb3_c2, r_sh3_ring_r_c2, r_sh3_az_c2, r_hp_pil_c2;
    logic               r_sh23_box_c2;
    logic signed [15:0] r_d_sh2_c3, r_d_ring3_c3, r_d_hp_c3, r_d_orb_c3;
    logic               r_sh23_box_c3;
    logic signed [15:0] d_sh23_c3, d_sh23_pipe [0:9];
    logic               sh23_is_orb_c3, sh23_is_orb_pipe [0:9];
    logic signed [15:0] r_pc_ax [0:7], r_pc_ay [0:7], r_pc_az [0:7];
    logic signed [15:0] r_pc_d [0:7], r_pc_m4 [0:3], r_pc_m2 [0:1];
    logic signed [15:0] d_pcarve_pipe [0:7];

    always_comb begin
        d_mon_c2 = 16'sh7FFF;
    end

    always_comb begin
        logic signed [15:0] ax2, az2, sp2_w, d_sp2, d_beam2;
        logic signed [15:0] ax3, ay3, az3, hp_px, hp_pz;
        logic signed [15:0] d_arch_min, d_sh_min, sh_sat;
        ax2 = r_sh2_ax;
        az2 = r_sh2_az;
        sp2_w = (r_sh2_dy > 16'sh01C0) ? 16'sh0050 : 16'sh0080;
        d_sp2 = max3(abs(ax2 - 16'sh0140) - sp2_w, abs(r_sh2_dy - 16'sh0080) - 16'sh0380, az2 - sp2_w);
        d_beam2 = max3(ax2 - 16'sh01C0, abs(r_sh2_dy - 16'sh0320) - 16'sh0040, az2 - 16'sh0058);
        sh2_arch_c1 = min2(d_sp2, d_beam2);
        d_orb2_c1 = gates_cleared[1] ? 16'sh1FFF : (max3(ax2, abs(r_sh2_dy - 16'sh0200), az2) - 16'sh0050);

        ax3 = abs(r_sh3_dx);
        ay3 = abs(r_sh3_dy - 16'sh0380);
        az3 = abs(r_sh3_dz);
        sh3_ring_r_c1 = max2(ax3, ay3) + (min2(ax3, ay3) >>> 2);
        sh3_az_c1 = az3;
        d_orb3_c1 = gates_cleared[2] ? 16'sh1FFF : (max3(ax3, ay3, az3) - 16'sh0050);

        hp_px = abs(abs(r_sh2_dx + 16'sh3C00) - 16'sh0400);
        hp_pz = abs(abs(r_sh2_dz + 16'sh1000) - 16'sh0800);
        hp_pil_c1 = max3(hp_px - 16'sh0080, abs(r_sh2_dy - 16'sh0080) - 16'sh0280, hp_pz - 16'sh0080);

        sh23_box_c1 = ((ax2 < 16'sh0300 && az2 < 16'sh0200 && r_sh2_dy > -16'sh0300 && r_sh2_dy < 16'sh0480) ||
                       (ax3 < 16'sh0380 && az3 < 16'sh0240 && r_sh3_dy > 16'sh0080 && r_sh3_dy < 16'sh0680) ||
                       (hp_px < 16'sh0200 && hp_pz < 16'sh0200 && r_sh2_dy > -16'sh0200 && r_sh2_dy < 16'sh0380));
        d_arch_min = min2(min2(r_d_sh2_c3, r_d_ring3_c3), r_d_hp_c3);
        sh23_is_orb_c3 = r_sh23_box_c3 && (r_d_orb_c3 < d_arch_min);
        d_sh_min = r_sh23_box_c3 ? min2(d_arch_min, r_d_orb_c3) : 16'sh1FFF;
        sh_sat = (d_sh_min > 16'sh1FFF) ? 16'sh1FFF : ((d_sh_min < -16'sh2000) ? -16'sh2000 : d_sh_min);
        d_sh23_c3 = sh_sat <<< 2;
    end

    always_comb begin
        logic signed [15:0] pbx, pby, pbz, lbx, lby, lbz, d_pillar, d_lintel, dp_raw, dp_sat;
        logic signed [15:0] om1, om2, om3, do_raw, do_sat, dr_raw, dr_sat;
        begin
            logic signed [15:0] d_spire, d_crown, d_plinth;
            pbx = r_pil_dx - 16'sh0070;
            pby = abs(r_pil_dy - 16'sh00E0) - 16'sh01E0;
            pbz = abs(r_pil_dz) - 16'sh0070;
            d_pillar = max3(pbx, pby, pbz);
            d_spire = max3(r_pil_dx - 16'sh0038, abs(r_pil_dy - 16'sh0320) - 16'sh00A0, abs(r_pil_dz) - 16'sh0038);
            lbx = abs(pos_x[0]) - 16'sh0280;
            lby = abs(r_pil_dy - 16'sh02D0) - 16'sh0048;
            lbz = abs(r_pil_dz) - 16'sh0088;
            d_lintel = max3(lbx, lby, lbz);
            d_crown = max3(abs(pos_x[0]) - 16'sh0160, abs(r_pil_dy - 16'sh0350) - 16'sh0038, abs(r_pil_dz) - 16'sh0060);
            d_plinth = max3(abs(pos_x[0]) - 16'sh02C0, abs(r_pil_dy + 16'sh0140) - 16'sh0180, abs(r_pil_dz) - 16'sh0140);
            pil_d1_c1 = min2(d_pillar, d_spire);
            pil_d2_c1 = min2(min2(d_lintel, d_crown), d_plinth);
            dp_raw = min2(r_pil_d1_c2, r_pil_d2_c2);
            dp_sat = (dp_raw > 16'sh1FFF) ? 16'sh1FFF : ((dp_raw < -16'sh2000) ? -16'sh2000 : dp_raw);
            d_pil_c2 = dp_sat <<< 1;
        end

        orb_m1_c1 = max3(r_orb_ax, r_orb_ay, r_orb_az);
        orb_m3_c1 = min3(r_orb_ax, r_orb_ay, r_orb_az);
        orb_m2_c1 = r_orb_ax + r_orb_ay + r_orb_az - orb_m1_c1 - orb_m3_c1;
        d_orb_c1  = 16'sh7FFF;
        if (orb_r != 8'd0) begin
            do_raw = r_orb_m1 + (r_orb_m2 >>> 2) + (r_orb_m3 >>> 2) - $signed({8'd0, orb_r});
            do_sat = (do_raw > 16'sh1FFF) ? 16'sh1FFF : ((do_raw < -16'sh2000) ? -16'sh2000 : do_raw);
            d_orb_c2 = do_sat <<< 1;
        end else begin
            d_orb_c2 = 16'sh7FFF;
        end

        if (relic_en) begin
            dr_raw = ((r_rel_ax + r_rel_ay + r_rel_az) >>> 1) - 16'sh0030;
            dr_sat = (dr_raw > 16'sh1FFF) ? 16'sh1FFF : ((dr_raw < -16'sh2000) ? -16'sh2000 : dr_raw);
            d_rel_c1 = dr_sat <<< 1;
        end else begin
            d_rel_c1 = 16'sh7FFF;
        end
    end

    logic signed [15:0] pc_d_comb [0:7];
    always_comb begin
        logic signed [15:0] m1, m2, m3;
        for (int i = 0; i < 8; i++) begin
            if (p_carve_en[i]) begin
                m1 = max3(r_pc_ax[i], r_pc_ay[i], r_pc_az[i]);
                m3 = min3(r_pc_ax[i], r_pc_ay[i], r_pc_az[i]);
                m2 = r_pc_ax[i] + r_pc_ay[i] + r_pc_az[i] - m1 - m3;
                pc_d_comb[i] = m1 + (m2 >>> 2) + (m3 >>> 2) - 16'sh00C0;
            end else begin
                pc_d_comb[i] = 16'sh1FFF;
            end
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_mon_dx <= 16'sh0000; r_mon_dy <= 16'sh0000; r_mon_dz <= 16'sh0000;
            r_mon_lx <= 16'sh0000; r_mon_ly <= 16'sh0000; r_mon_lz <= 16'sh0000;
            r_pil_dx <= 16'sh0000; r_pil_dy <= 16'sh0000; r_pil_dz <= 16'sh0000;
            r_pil_d1_c2 <= 16'sh1FFF; r_pil_d2_c2 <= 16'sh1FFF;
            r_orb_ax <= 16'sh1FFF; r_orb_ay <= 16'sh1FFF; r_orb_az <= 16'sh1FFF;
            r_orb_m1 <= 16'sh1FFF; r_orb_m2 <= 16'sh1FFF; r_orb_m3 <= 16'sh1FFF;
            r_rel_ax <= 16'sh1FFF; r_rel_ay <= 16'sh1FFF; r_rel_az <= 16'sh1FFF;
            r_sh2_dx <= 16'sh0000; r_sh2_dy <= 16'sh0000; r_sh2_dz <= 16'sh0000; r_sh2_ax <= 16'sh0000; r_sh2_az <= 16'sh0000;
            r_sh3_dx <= 16'sh0000; r_sh3_dy <= 16'sh0000; r_sh3_dz <= 16'sh0000;
            r_sh2_arch_c2 <= 16'sh1FFF; r_sh3_ring_r_c2 <= 16'sh1FFF; r_sh3_az_c2 <= 16'sh1FFF; r_hp_pil_c2 <= 16'sh1FFF;
            r_d_orb2_c2 <= 16'sh1FFF; r_d_orb3_c2 <= 16'sh1FFF;
            r_sh23_box_c2 <= 1'b0;
            r_d_sh2_c3 <= 16'sh1FFF; r_d_ring3_c3 <= 16'sh1FFF; r_d_hp_c3 <= 16'sh1FFF; r_d_orb_c3 <= 16'sh1FFF;
            r_sh23_box_c3 <= 1'b0;
            for (int i = 0; i < 10; i++) begin
                d_sh23_pipe[i] <= 16'sh7FFF;
                sh23_is_orb_pipe[i] <= 1'b0;
            end
            for (int i = 0; i < 8; i++) begin
                r_pc_ax[i] <= 16'sh1FFF; r_pc_ay[i] <= 16'sh1FFF; r_pc_az[i] <= 16'sh1FFF;
                r_pc_d[i]  <= 16'sh1FFF;
            end
            for (int i = 0; i < 4; i++) r_pc_m4[i] <= 16'sh1FFF;
            for (int i = 0; i < 2; i++) r_pc_m2[i] <= 16'sh1FFF;
            for (int i = 0; i < 10; i++) d_mon_pipe[i] <= 16'sh7FFF;
            for (int i = 0; i < 10; i++) d_pil_pipe[i] <= 16'sh7FFF;
            for (int i = 0; i < 12; i++) begin
                d_orb_pipe[i] <= 16'sh7FFF;
                d_rel_pipe[i] <= 16'sh7FFF;
            end
            for (int i = 0; i < 8; i++)  d_pcarve_pipe[i] <= 16'sh7FFF;
        end else begin
            r_mon_dx <= pos_x_in;
            r_mon_dy <= pos_y_in - (-16'sh0130 + $signed({7'd0, mon_rise, 1'b0}));
            r_mon_dz <= pos_z_in - 16'sh1E00;

            r_mon_lx <= r_mon_dx;
            r_mon_ly <= r_mon_dy - 16'((32'(r_mon_dz) * 32'($signed({9'd0, mon_rise[7:1]}))) >>> 8);
            r_mon_lz <= r_mon_dz;

            d_mon_pipe[0] <= d_mon_c2;
            for (int i = 1; i < 10; i++) d_mon_pipe[i] <= d_mon_pipe[i-1];

            r_pil_dx <= abs(abs(pos_x_in) - 16'sh01E0);
            r_pil_dy <= pos_y_in;
            r_pil_dz <= pos_z_in - 16'sh1C00;
            r_pil_d1_c2 <= pil_d1_c1;
            r_pil_d2_c2 <= pil_d2_c1;
            d_pil_pipe[0] <= d_pil_c2;
            for (int i = 1; i < 10; i++) d_pil_pipe[i] <= d_pil_pipe[i-1];

            r_orb_ax <= abs(pos_x_in);
            r_orb_ay <= abs(pos_y_in - 16'sh0240);
            r_orb_az <= abs(pos_z_in - 16'sh1C00);
            r_orb_m1 <= orb_m1_c1;
            r_orb_m2 <= orb_m2_c1;
            r_orb_m3 <= orb_m3_c1;
            d_orb_pipe[0] <= d_orb_c2;
            for (int i = 1; i < 12; i++) d_orb_pipe[i] <= d_orb_pipe[i-1];

            r_rel_ax <= abs(pos_x_in - relic_x);
            r_rel_ay <= abs(pos_y_in - relic_y);
            r_rel_az <= abs(pos_z_in - relic_z);
            d_rel_pipe[0] <= d_rel_c1;
            for (int i = 1; i < 12; i++) d_rel_pipe[i] <= d_rel_pipe[i-1];

            r_sh2_dx <= pos_x_in + 16'sh2000;
            r_sh2_dy <= pos_y_in;
            r_sh2_dz <= pos_z_in - 16'sh3400;
            r_sh2_ax <= abs(pos_x_in + 16'sh2000);
            r_sh2_az <= abs(pos_z_in - 16'sh3400);
            r_sh3_dx <= pos_x_in - 16'sh2000;
            r_sh3_dy <= pos_y_in;
            r_sh3_dz <= pos_z_in - 16'sh3400;
            r_sh2_arch_c2 <= sh2_arch_c1;
            r_sh3_ring_r_c2 <= sh3_ring_r_c1;
            r_sh3_az_c2 <= sh3_az_c1;
            r_hp_pil_c2 <= hp_pil_c1;
            r_d_orb2_c2 <= d_orb2_c1;
            r_d_orb3_c2 <= d_orb3_c1;
            r_sh23_box_c2 <= sh23_box_c1;
            r_d_sh2_c3    <= r_sh2_arch_c2;
            r_d_ring3_c3  <= max2(abs(r_sh3_ring_r_c2 - 16'sh01C0) - 16'sh0040, r_sh3_az_c2 - 16'sh0050);
            r_d_hp_c3     <= r_hp_pil_c2;
            r_d_orb_c3    <= min2(r_d_orb2_c2, r_d_orb3_c2);
            r_sh23_box_c3 <= r_sh23_box_c2;
            d_sh23_pipe[0] <= d_sh23_c3;
            sh23_is_orb_pipe[0] <= sh23_is_orb_c3;
            for (int i = 1; i < 10; i++) begin
                d_sh23_pipe[i] <= d_sh23_pipe[i-1];
                sh23_is_orb_pipe[i] <= sh23_is_orb_pipe[i-1];
            end

            for (int i = 0; i < 8; i++) begin
                r_pc_ax[i] <= abs(pos_x_in - p_carve_x[i]);
                r_pc_ay[i] <= abs(pos_y_in - p_carve_y[i]);
                r_pc_az[i] <= abs(pos_z_in - p_carve_z[i]);
                r_pc_d[i]  <= pc_d_comb[i];
            end
            for (int i = 0; i < 4; i++) r_pc_m4[i] <= min2(r_pc_d[2*i], r_pc_d[2*i+1]);
            r_pc_m2[0] <= min2(r_pc_m4[0], r_pc_m4[1]);
            r_pc_m2[1] <= min2(r_pc_m4[2], r_pc_m4[3]);
            begin
                logic signed [15:0] pc_min, pc_sat;
                pc_min = min2(r_pc_m2[0], r_pc_m2[1]);
                pc_sat = (pc_min > 16'sh1FFF) ? 16'sh1FFF : ((pc_min < -16'sh2000) ? -16'sh2000 : pc_min);
                d_pcarve_pipe[0] <= pc_sat <<< 2;
            end
            for (int i = 1; i < 8; i++) d_pcarve_pipe[i] <= d_pcarve_pipe[i-1];
        end
    end

    logic        in_arena_c0, in_arena_c1;
    logic [3:0]  r_bin_valid_c2;
    logic [63:0] prim_rd_data [0:3];
    logic signed [15:0] r_sb_ax [0:3], r_sb_ay [0:3], r_sb_az [0:3], r_sb_r [0:3];
    logic        [1:0]  r_sb_shp [0:3], r_sb_op;
    logic        [3:0]  r_sb_en;
    logic signed [15:0] sb_d_comb [0:3], r_sb_add_d [0:1], r_sb_sub_d [0:1], r_sb_add_m2, r_sb_sub_m2;
    logic signed [15:0] d_sbin_add_pipe [0:6], d_sbin_sub_pipe [0:6];

    always_comb begin
        logic [3:0] bx_s, by_s, bz_s;
        bx_s = pos_x_in[14:11] + 4'd8;
        by_s = pos_y_in[14:11] + 4'd8;
        bz_s = pos_z_in[14:11] + 4'd8;
        bin_bram_addr = {by_s, bz_s, bx_s};
        in_arena_c0 = (pos_x_in >= -16'sh4000 && pos_x_in < 16'sh4000 &&
                       pos_y_in >= -16'sh4000 && pos_y_in < 16'sh4000 &&
                       pos_z_in >= -16'sh4000 && pos_z_in < 16'sh4000);
    end

    prim_lutram prim_lutram_inst (
        .clk(clk),
        .wr_en(prim_wr_en),
        .wr_addr(prim_wr_addr),
        .wr_data(prim_wr_data),
        .rd_addr0(bin_bram_dout[5:0]),
        .rd_addr1(bin_bram_dout[13:8]),
        .rd_addr2(bin_bram_dout[21:16]),
        .rd_addr3(bin_bram_dout[29:24]),
        .rd_data0(prim_rd_data[0]),
        .rd_data1(prim_rd_data[1]),
        .rd_data2(prim_rd_data[2]),
        .rd_data3(prim_rd_data[3])
    );

    always_comb begin
        for (int k = 0; k < 4; k++) begin
            if (k < 2 && r_sb_en[k]) begin
                logic signed [15:0] hx, hy, hz;
                hx = (r_sb_shp[k] == 2'b11) ? (r_sb_r[k] <<< 1) : r_sb_r[k];
                hy = (r_sb_shp[k] == 2'b10) ? (r_sb_r[k] <<< 2) : r_sb_r[k];
                hz = (r_sb_shp[k] == 2'b11) ? (r_sb_r[k] >>> 1) : r_sb_r[k];
                sb_d_comb[k] = max3(r_sb_ax[k] - hx, r_sb_ay[k] - hy, r_sb_az[k] - hz);
            end else begin
                sb_d_comb[k] = 16'sh1FFF;
            end
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            in_arena_c1    <= 1'b0;
            r_bin_valid_c2 <= 4'd0;
            r_sb_en        <= 4'd0;
            r_sb_op        <= 2'd0;
            for (int k = 0; k < 4; k++) begin
                r_sb_ax[k]  <= 16'sh1FFF; r_sb_ay[k] <= 16'sh1FFF; r_sb_az[k] <= 16'sh1FFF;
                r_sb_r[k]   <= 16'sh0000; r_sb_shp[k] <= 2'd0;
            end
            r_sb_add_d[0] <= 16'sh1FFF; r_sb_add_d[1] <= 16'sh1FFF;
            r_sb_sub_d[0] <= 16'sh1FFF; r_sb_sub_d[1] <= 16'sh1FFF;
            r_sb_add_m2   <= 16'sh1FFF; r_sb_sub_m2   <= 16'sh1FFF;
            for (int i = 0; i < 7; i++) begin
                d_sbin_add_pipe[i] <= 16'sh7FFF;
                d_sbin_sub_pipe[i] <= 16'sh7FFF;
            end
        end else begin
            in_arena_c1    <= in_arena_c0;
            r_bin_valid_c2 <= {
                2'b00,
                (bin_bram_dout[15:8]  != 8'hFF) && in_arena_c1,
                (bin_bram_dout[7:0]   != 8'hFF) && in_arena_c1
            };
            for (int k = 0; k < 2; k++) begin
                logic signed [15:0] dy_sb;
                dy_sb = pos_y[1] - $signed(prim_rd_data[k][31:16]);
                r_sb_en[k]  <= r_bin_valid_c2[k] && prim_rd_data[k][63];
                r_sb_op[k]  <= prim_rd_data[k][62];
                r_sb_shp[k] <= prim_rd_data[k][61:60];
                r_sb_r[k]   <= $signed({4'd0, prim_rd_data[k][59:48]});
                r_sb_ax[k]  <= abs((pos_x[1] - $signed(prim_rd_data[k][47:32])) + (prim_rd_data[k][38] ? (dy_sb >>> 3) : -(dy_sb >>> 3)));
                r_sb_ay[k]  <= abs(dy_sb);
                r_sb_az[k]  <= abs((pos_z[1] - $signed(prim_rd_data[k][15:0]))  + (prim_rd_data[k][39] ? (dy_sb >>> 3) : -(dy_sb >>> 3)));
                r_sb_add_d[k] <= !r_sb_op[k] ? sb_d_comb[k] : 16'sh1FFF;
                r_sb_sub_d[k] <=  r_sb_op[k] ? sb_d_comb[k] : 16'sh1FFF;
            end
            r_sb_add_m2 <= min2(r_sb_add_d[0], r_sb_add_d[1]);
            r_sb_sub_m2 <= min2(r_sb_sub_d[0], r_sb_sub_d[1]);
            begin
                logic signed [15:0] add_sat, sub_sat;
                add_sat = (r_sb_add_m2 > 16'sh1FFF) ? 16'sh1FFF : ((r_sb_add_m2 < -16'sh2000) ? -16'sh2000 : r_sb_add_m2);
                sub_sat = (r_sb_sub_m2 > 16'sh1FFF) ? 16'sh1FFF : ((r_sb_sub_m2 < -16'sh2000) ? -16'sh2000 : r_sb_sub_m2);
                d_sbin_add_pipe[0] <= add_sat <<< 2;
                d_sbin_sub_pipe[0] <= sub_sat <<< 2;
            end
            for (int i = 1; i < 7; i++) begin
                d_sbin_add_pipe[i] <= d_sbin_add_pipe[i-1];
                d_sbin_sub_pipe[i] <= d_sbin_sub_pipe[i-1];
            end
        end
    end

    logic signed [15:0] r_d_gm, r_d_pil_carved;
    logic        [3:0]  r_mat_gm, r_pil_mat_id;
    logic               r_is_g_gm;
    logic signed [15:0] d_ground_pipe [0:10];
    logic [3:0] mat_id_out_pipe [0:12];
    
    // Coral Pipeline Declarations (0 DSPs, Cycles 1–12)
    logic signed [15:0] flood_margin_c1, cx_c1, cz_c1;
    logic        coral_valid_c1;
    logic signed [15:0] cx_c2, cz_c2, bloom_r_c2;
    logic        coral_valid_c2;
    logic signed [15:0] cx_c3, cy_c3, cz_c3, bloom_r_c3;
    logic        coral_valid_c3;
    logic signed [15:0] bloom_r_c4, coral_max_c4, coral_mid_c4, coral_min_c4, cy_abs_flattened;
    logic        coral_valid_c4;
    logic signed [15:0] d_coral_pipe [0:5];
    logic signed [15:0] d_coral_c12;
    logic signed [15:0] cx_c2d, cz_c2d, bloom_r_c2d;
    logic        coral_valid_c2d;
    logic signed [15:0] r_u_b_c0d, r_sw_u_c0d;
    logic               r_zw_neg_c0d, r_sw_neg_c0d, r_xp_sign_c0d, r_ax_ok_c0d;
    logic fish_valid_c2_d3;
    logic signed [15:0] fx_wig_c2_d3, fz_c2_d3, y_arc_c2_d3;

    // Leaping Golden Fish SDF Pipeline (0 DSPs, Cycles 1–13)
    logic fish_valid_c1, fish_valid_c2, fish_valid_c2_d1, fish_valid_c2_d2, fish_valid_c3, fish_valid_c4;
    logic signed [15:0] fx_wig_c1, fz_c1, y_arc_c1;
    logic signed [15:0] fx_wig_c2, fz_c2, y_arc_c2;
    logic signed [15:0] r_flx_c2, r_flz_c2, r_y_arc_c2, r_f_orb_sin_c2, r_f_orb_cos_c2;
    logic               r_fv_c2;
    logic signed [15:0] fx_wig_c2_d1, fz_c2_d1, y_arc_c2_d1;
    logic signed [15:0] fx_wig_c2_d2, fz_c2_d2, y_arc_c2_d2;
    logic signed [15:0] fx_wig_c3, fy_c3, fz_c3, fz_wig;
    logic signed [15:0] fish_max_c2, fish_mid_c2, fish_min_c2, ax;
    logic signed [15:0] d_fish_pipe [0:3];
    logic signed [15:0] d_fish_c12;
    logic signed [15:0] r_sin_fish_yaw, r_cos_fish_yaw;
    logic signed [15:0] r_fish_orb_sin, r_fish_orb_cos;
    logic signed [15:0] r_f_dx, r_f_dz;
    logic signed [15:0] world_radius_c0, r_world_radius, depth_c1;
    logic signed [15:0] g_sum;
    logic signed [15:0] r_g_sum;
    logic signed [15:0] g_sum_pipe [0:9]; // 10 cycle delay to match sqrt_sq_D
    logic signed [15:0] height, height_seabed, height_c3c, r_pos_y_c3_d1;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_d_gm         <= 16'sh7FFF;
            r_mat_gm       <= 4'd3;
            r_is_g_gm      <= 1'b1;
            r_water_foam_gm <= 2'd0;
            r_d_pil_carved <= 16'sh7FFF;
            r_pil_mat_id   <= 4'd5;
            flood_margin_c1 <= 16'sh0000;
            cx_c1 <= 16'sh0000;
            cz_c1 <= 16'sh0000;
            coral_valid_c1 <= 1'b0;
            cx_c2 <= 16'sh0000;
            cz_c2 <= 16'sh0000;
            bloom_r_c2 <= 16'sh0000;
            coral_valid_c2 <= 1'b0;
            cx_c3 <= 16'sh0000;
            cy_c3 <= 16'sh0000;
            cz_c3 <= 16'sh0000;
            bloom_r_c3 <= 16'sh0000;
            coral_valid_c3 <= 1'b0;
            bloom_r_c4 <= 16'sh0000;
            coral_max_c4 <= 16'sh0000;
            coral_mid_c4 <= 16'sh0000;
            coral_min_c4 <= 16'sh0000;
            coral_valid_c4 <= 1'b0;
            d_coral_c12 <= 16'sh7FFF;
            cx_c2d <= 16'sh0000; cz_c2d <= 16'sh0000; bloom_r_c2d <= 16'sh0000; coral_valid_c2d <= 1'b0;
            fish_valid_c2_d3 <= 1'b0; fx_wig_c2_d3 <= 16'sh7FFF; fz_c2_d3 <= 16'sh7FFF; y_arc_c2_d3 <= 16'sh0000;
            for (int i = 0; i < 6; i++) begin
                d_coral_pipe[i] <= 16'sh7FFF;
            end
            
            // Fish pipeline reset
            fish_valid_c1 <= 1'b0;
            fish_valid_c2 <= 1'b0;
            fish_valid_c2_d1 <= 1'b0;
            fish_valid_c2_d2 <= 1'b0;
            fish_valid_c3 <= 1'b0;
            fish_valid_c4 <= 1'b0;
            r_sin_fish_yaw <= 16'sh0000;
            r_cos_fish_yaw <= 16'sh0100;
            r_fish_orb_sin <= 16'sh0000;
            r_fish_orb_cos <= 16'sh0100;
            r_f_dx <= 16'sh0000;
            r_f_dz <= 16'sh0000;
            fx_wig_c1 <= 16'sh7FFF;
            fz_c1 <= 16'sh7FFF;
            y_arc_c1 <= 16'sh0000;
            fx_wig_c2 <= 16'sh7FFF;
            fz_c2 <= 16'sh7FFF;
            y_arc_c2 <= 16'sh0000;
            r_flx_c2 <= 16'sh0000; r_flz_c2 <= 16'sh0000; r_y_arc_c2 <= 16'sh0000;
            r_f_orb_sin_c2 <= 16'sh0000; r_f_orb_cos_c2 <= 16'sh0100; r_fv_c2 <= 1'b0;
            fx_wig_c2_d1 <= 16'sh7FFF;
            fz_c2_d1 <= 16'sh7FFF;
            y_arc_c2_d1 <= 16'sh0000;
            fx_wig_c2_d2 <= 16'sh7FFF;
            fz_c2_d2 <= 16'sh7FFF;
            y_arc_c2_d2 <= 16'sh0000;
            fx_wig_c3 <= 16'sh7FFF;
            fy_c3 <= 16'sh7FFF;
            fz_c3 <= 16'sh7FFF;
            fish_max_c2 <= 16'sh7FFF;
            fish_mid_c2 <= 16'sh7FFF;
            fish_min_c2 <= 16'sh7FFF;
            d_fish_c12 <= 16'sh7FFF;
            for (int i = 0; i < 4; i++) begin
                d_fish_pipe[i] <= 16'sh7FFF;
            end
        end else begin
            logic signed [15:0] diff_gm, h_gm, d_all_c;
            logic signed [15:0] flood_margin_clamped;
            logic signed [15:0] cx_abs, cy_abs, cz_abs;
            logic signed [15:0] r_coral, d_mound, d_mound_sat, d_mound_q6_10, d_cg;
            logic signed [15:0] z_swim, flx, flz, fx, fz, y_arc, wiggle_x, oz;
            logic [7:0]         fish_hash, arc_phase, arc_tri, wig_phase, wig_tri;
            logic signed [15:0] abs_fx, abs_fy, abs_fz, abs_fz_wig, L, az;
            logic signed [15:0] d_fish_raw, d_fish_q6_10;

            r_d_gm <= d_ground_pipe[4];
            begin
                logic signed [15:0] foam_thresh;
                foam_thresh = 16'sd104 - $signed({10'd0, lip_pipe[8], 3'd0});
                r_mat_gm  <= underwater_pass_pipe[11] ? 4'd3 : mat_id_out_pipe[10];
                r_is_g_gm <= 1'b1;
                if (!underwater_pass_pipe[11] && mat_id_out_pipe[10] == 4'd1) begin
                    if (lip_pipe[8] == 3'd7)
                        r_water_foam_gm <= 2'd3;
                    else if (g_sum_pipe[8] > foam_thresh)
                        r_water_foam_gm <= (lip_pipe[8] >= 3'd3) ? 2'd2 : 2'd1;
                    else
                        r_water_foam_gm <= 2'd0;
                end else begin
                    r_water_foam_gm <= 2'd0;
                end
            end

            begin
                logic signed [15:0] d_pil_u;
                d_pil_u = min2(d_pil_pipe[9], d_sbin_add_pipe[6]);
                r_d_pil_carved <= (d_sbin_sub_pipe[6] < 16'sh4000) ? max2(d_pil_u, -d_sbin_sub_pipe[6]) : d_pil_u;
            end
            r_pil_mat_id   <= 4'd5;

            // Cycle 1: randomized coral cell jitter & density
            begin
                logic [6:0] c_ix, c_iz, c_hx, c_hz;
                logic signed [15:0] c_jx, c_jz;
                c_ix = pos_x[0][15:9];
                c_iz = pos_z[0][15:9];
                c_hx = (c_ix ^ {c_iz[3:0], c_iz[6:4]}) + 7'd29;
                c_hz = (c_iz ^ {c_ix[2:0], c_ix[6:3]}) + 7'd53;
                c_jx = $signed({{9{c_hx[5]}}, c_hx[5:0], 1'b0});
                c_jz = $signed({{9{c_hz[5]}}, c_hz[5:0], 1'b0});
                flood_margin_c1 <= water_radius - r_world_radius;
                cx_c1 <= {{7{pos_x[0][8]}}, pos_x[0][8:0]} - c_jx;
                cz_c1 <= {{7{pos_z[0][8]}}, pos_z[0][8:0]} - c_jz;
                coral_valid_c1 <= underwater_pass_pipe[0] && (pos_z[0] > 16'sd5632) && ((c_hx[1:0] ^ c_hz[1:0]) != 2'b00) && (water_radius > r_world_radius) && ((water_radius - r_world_radius) > 16'sh0080) && (r_world_radius > 16'sh0180);
            end

            // Cycle 2:
            cx_c2 <= cx_c1;
            cz_c2 <= cz_c1;
            coral_valid_c2 <= coral_valid_c1;
            flood_margin_clamped = (flood_margin_c1 >>> 2);
            if (flood_margin_clamped < 16'sh0000) begin
                bloom_r_c2 <= 16'sh0000;
            end else if (flood_margin_clamped > 16'sh0070) begin
                bloom_r_c2 <= 16'sh0070;
            end else begin
                bloom_r_c2 <= flood_margin_clamped;
            end

            // Cycle 3: anchor Y directly to local seafloor height_seabed
            cx_c2d <= cx_c2;
            cz_c2d <= cz_c2;
            coral_valid_c2d <= coral_valid_c2;
            bloom_r_c2d <= bloom_r_c2;
            cx_c3 <= cx_c2d;
            cz_c3 <= cz_c2d;
            coral_valid_c3 <= coral_valid_c2d;
            bloom_r_c3 <= bloom_r_c2d;
            cy_c3 <= pos_y[3] - (height_seabed - 16'sh0010);

            // Cycle 4: 3-way sort
            coral_valid_c4 <= coral_valid_c3;
            bloom_r_c4 <= bloom_r_c3;
            cx_abs = (cx_c3 < 16'sh0000) ? -cx_c3 : cx_c3;
            cy_abs = (cy_c3 < 16'sh0000) ? -cy_c3 : cy_c3;
            cz_abs = (cz_c3 < 16'sh0000) ? -cz_c3 : cz_c3;
            cy_abs_flattened = cy_abs + (cy_abs >>> 1);

            if (cx_abs >= cy_abs_flattened && cx_abs >= cz_abs) begin
                coral_max_c4 <= cx_abs;
                if (cy_abs_flattened >= cz_abs) begin
                    coral_mid_c4 <= cy_abs_flattened;
                    coral_min_c4 <= cz_abs;
                end else begin
                    coral_mid_c4 <= cz_abs;
                    coral_min_c4 <= cy_abs_flattened;
                end
            end else if (cy_abs_flattened >= cx_abs && cy_abs_flattened >= cz_abs) begin
                coral_max_c4 <= cy_abs_flattened;
                if (cx_abs >= cz_abs) begin
                    coral_mid_c4 <= cx_abs;
                    coral_min_c4 <= cz_abs;
                end else begin
                    coral_mid_c4 <= cz_abs;
                    coral_min_c4 <= cx_abs;
                end
            end else begin
                coral_max_c4 <= cz_abs;
                if (cx_abs >= cy_abs_flattened) begin
                    coral_mid_c4 <= cx_abs;
                    coral_min_c4 <= cy_abs_flattened;
                end else begin
                    coral_mid_c4 <= cy_abs_flattened;
                    coral_min_c4 <= cx_abs;
                end
            end

            // Cycle 5:
            r_coral = coral_max_c4 + (coral_mid_c4 >>> 1) + (coral_min_c4 >>> 2);
            d_mound = r_coral - bloom_r_c4;
            if (d_mound > 16'sh1FFF) begin
                d_mound_sat = 16'sh1FFF;
            end else if (d_mound < -16'sh2000) begin
                d_mound_sat = -16'sh2000;
            end else begin
                d_mound_sat = d_mound;
            end
            d_mound_q6_10 = d_mound_sat <<< 2;
            d_coral_pipe[0] <= (!coral_valid_c4 || (bloom_r_c4 == 16'sh0000)) ? 16'sh7FFF : d_mound_q6_10;

            for (int i = 1; i < 6; i++) begin
                d_coral_pipe[i] <= d_coral_pipe[i-1];
            end

            d_cg = d_coral_pipe[5] + g_sum_pipe[8];
            if (d_coral_pipe[5] < 16'sh7FFF) begin
                d_coral_c12 <= d_cg - (d_cg >>> 2);
            end else begin
                d_coral_c12 <= 16'sh7FFF;
            end

            r_sin_fish_yaw <= sin_fish_yaw_comb;
            r_cos_fish_yaw <= cos_fish_yaw_comb;
            r_fish_orb_sin <= fish_orb_sin_comb;
            r_fish_orb_cos <= fish_orb_cos_comb;
            begin
                logic signed [15:0] fdx0, fdz0;
                logic [7:0] f_phase_off;
                fdx0 = pos_x[0] - fish_x;
                fdz0 = pos_z[0] - fish_z;
                if (fdx0 > 16'sd768 && fdz0 >= 16'sd0) begin
                    r_f_dx      <= fdx0 - 16'sd1536;
                    r_f_dz      <= fdz0 - 16'sd1024;
                    f_phase_off  = 8'd64;
                end else if (fdx0 < -16'sd768 && fdz0 >= 16'sd0) begin
                    r_f_dx      <= fdx0 + 16'sd1536;
                    r_f_dz      <= fdz0 - 16'sd1280;
                    f_phase_off  = 8'd128;
                end else if (fdz0 < -16'sd768) begin
                    r_f_dx      <= fdx0 - 16'sd256;
                    r_f_dz      <= fdz0 + 16'sd1536;
                    f_phase_off  = 8'd192;
                end else begin
                    r_f_dx      <= fdx0;
                    r_f_dz      <= fdz0;
                    f_phase_off  = 8'd0;
                end
                arc_phase = anim_phase + f_phase_off;
            end
            fish_valid_c1 <= (water_radius > r_world_radius) && ((water_radius - r_world_radius) > 16'sh0080) && (pos_y[0] > 16'shFE00) && (pos_y[0] < 16'sh0140);
            arc_tri = {1'b0, (arc_phase[7] ? ~arc_phase[6:0] : arc_phase[6:0])};
            y_arc_c1 <= (arc_tri > 8'd96) ? {6'd0, (arc_tri - 8'd96), 2'd0} : 16'sh0000;

            // Cycle 2:
            flx = 16'((32'(r_f_dx) * 32'(r_cos_fish_yaw) - 32'(r_f_dz) * 32'(r_sin_fish_yaw)) >>> 8);
            flz = 16'((32'(r_f_dx) * 32'(r_sin_fish_yaw) + 32'(r_f_dz) * 32'(r_cos_fish_yaw)) >>> 8);
            r_flx_c2 <= flx;
            r_flz_c2 <= flz;
            r_fv_c2  <= fish_valid_c1;
            r_y_arc_c2 <= y_arc_c1;
            r_f_orb_sin_c2 <= r_fish_orb_sin;
            r_f_orb_cos_c2 <= r_fish_orb_cos;

            if (r_flz_c2 < -16'sh0020) begin
                fx = abs(r_flx_c2) - (16'sh0064 + 16'((32'(r_f_orb_cos_c2) * 32'sd40) >>> 8));
                oz = 16'sh007C + 16'((32'(r_f_orb_sin_c2) * 32'sd36) >>> 8);
                fz = r_flz_c2 + oz;
            end else begin
                fx = r_flx_c2;
                fz = r_flz_c2;
            end

            wig_phase = {fz[6:0], 1'b0} + {anim_phase[4:0], 3'd0};
            wig_tri = {1'b0, (wig_phase[7] ? ~wig_phase[6:0] : wig_phase[6:0])};
            wiggle_x = $signed({9'd0, wig_tri}) - 16'sd64;

            fish_valid_c2_d1 <= r_fv_c2 && (abs(r_flx_c2) < 16'sh0100) && (abs(r_flz_c2) < 16'sh0100);
            fx_wig_c2_d1     <= fx + (wiggle_x >>> 2);
            fz_c2_d1         <= fz;
            y_arc_c2_d1      <= r_y_arc_c2;

            fish_valid_c2_d2 <= fish_valid_c2_d1;
            fx_wig_c2_d2     <= fx_wig_c2_d1;
            fz_c2_d2         <= fz_c2_d1;
            y_arc_c2_d2      <= y_arc_c2_d1;

            fish_valid_c2_d3 <= fish_valid_c2_d2;
            fx_wig_c2_d3     <= fx_wig_c2_d2;
            fz_c2_d3         <= fz_c2_d2;
            y_arc_c2_d3      <= y_arc_c2_d2;

            fish_valid_c3 <= fish_valid_c2_d3;
            fx_wig_c3 <= fx_wig_c2_d3;
            fz_c3 <= fz_c2_d3;
            fy_c3 <= r_pos_y_c3_d1 - (height_c3c - 16'sh0050 + y_arc_c2_d3);

            // Cycle 4: 3-way sort
            fish_valid_c4 <= fish_valid_c3;

            L = 16'sh0038;
            abs_fx = abs(fx_wig_c3);
            abs_fy = abs(fy_c3);
            abs_fz = abs(fz_c3);
            
            fz_wig = fz_c3 + (fz_c3 >>> 5);
            abs_fz_wig = abs(fz_wig);
            
            ax = abs_fx <<< 1;
            az = (abs_fz > L) ? (abs_fz - L) : 16'sh0000;

            if (ax >= abs_fy && ax >= az) begin
                fish_max_c2 <= ax;
                if (abs_fy >= az) begin
                    fish_mid_c2 <= abs_fy;
                    fish_min_c2 <= az;
                end else begin
                    fish_mid_c2 <= az;
                    fish_min_c2 <= abs_fy;
                end
            end else if (abs_fy >= ax && abs_fy >= az) begin
                fish_max_c2 <= abs_fy;
                if (ax >= az) begin
                    fish_mid_c2 <= ax;
                    fish_min_c2 <= az;
                end else begin
                    fish_mid_c2 <= az;
                    fish_min_c2 <= ax;
                end
            end else begin
                fish_max_c2 <= az;
                if (ax >= abs_fy) begin
                    fish_mid_c2 <= ax;
                    fish_min_c2 <= abs_fy;
                end else begin
                    fish_mid_c2 <= abs_fy;
                    fish_min_c2 <= ax;
                end
            end

            // Cycle 5:
            d_fish_raw = (fish_max_c2 + (fish_mid_c2 >>> 1) + (fish_min_c2 >>> 2)) - 16'sh000C;

            if (d_fish_raw > 16'sh1FFF) begin
                d_fish_q6_10 = 16'sh1FFF;
            end else if (d_fish_raw < -16'sh2000) begin
                d_fish_q6_10 = -16'sh2000;
            end else begin
                d_fish_q6_10 = d_fish_raw;
            end

            d_fish_pipe[0] <= fish_valid_c4 ? (d_fish_q6_10 <<< 2) : 16'sh7FFF;

            for (int i = 1; i < 4; i++) begin
                d_fish_pipe[i] <= d_fish_pipe[i-1];
            end

            if (d_fish_pipe[3] < 16'sh7FFF) begin
                d_fish_c12 <= d_fish_pipe[3] - (d_fish_pipe[3] >>> 2);
            end else begin
                d_fish_c12 <= 16'sh7FFF;
            end
        end
    end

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

    // Continuous anim_phase / 2 divider: steps +1 every 2nd anim_phase change,
    // seam-free across the 255->0 wrap (anim_phase >> 1 is not wrap-continuous).
    logic [7:0] anim_prev;
    logic       slow_div_tog;
    logic [7:0] anim_slow2;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            anim_prev    <= 8'd0;
            slow_div_tog <= 1'b0;
            anim_slow2   <= 8'd0;
        end else if (anim_phase != anim_prev) begin
            anim_prev <= anim_phase;
            slow_div_tog <= ~slow_div_tog;
            if (slow_div_tog) begin
                anim_slow2 <= anim_slow2 + 8'd1;
            end
        end
    end

    // Continuous anim_phase / 8 divider: +1 step every 8 anim_phase changes (fish orbit phase).
    logic [7:0] anim_prev8;
    logic [2:0] slow_div_cnt8;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            anim_prev8    <= 8'd0;
            slow_div_cnt8 <= 3'd0;
            anim_slow8    <= 8'd0;
        end else if (anim_phase != anim_prev8) begin
            anim_prev8 <= anim_phase;
            if (slow_div_cnt8 == 3'd7) begin
                slow_div_cnt8 <= 3'd0;
                anim_slow8    <= anim_slow8 + 8'd1;
            end else begin
                slow_div_cnt8 <= slow_div_cnt8 + 3'd1;
            end
        end
    end

    // Surface Mode Handling
    always_comb begin
        gx2 = 8'd0;
        gy2 = 8'd0;
        gz2 = 8'd0;

        case (surface_mode)
            2'b00: begin // 2-Octave Organic Gyroid FBM (water caustics & corals)
                gx  = pos_x_in[7:0] + pos_z_in[8:1] + anim_slow2;
                gy  = pos_y_in[7:0] - pos_x_in[8:1] - anim_phase;
                gz  = pos_z_in[7:0] + pos_y_in[8:1] + 8'd73;

                gx2 = {pos_x_in[5:0], 2'b0} - {pos_z_in[6:0], 1'b0} + 8'd37 - anim_slow2;
                gy2 = {pos_y_in[5:0], 2'b0} + {pos_x_in[6:0], 1'b0} + 8'd91 + anim_phase;
                gz2 = {pos_z_in[5:0], 2'b0} - {pos_y_in[6:0], 1'b0} + 8'd149;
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

    // Heightfield for dunes/ocean

    // Trochoidal Swell Configuration (Q8.8)
    localparam logic [7:0] TROCH_K_DUNE1  = 8'd24;
    localparam logic [7:0] TROCH_K_DUNE2  = 8'd16;
    localparam logic [7:0] TROCH_K_SWELL1 = 8'd56;
    localparam logic [7:0] TROCH_K_SWELL2 = 8'd40;

    function automatic logic signed [15:0] troch(input logic signed [15:0] s, input logic signed [15:0] c, input logic [7:0] K);
        logic signed [31:0] t;
        t = (((32'(s) * 32'(c)) >>> 13) * 32'($signed(K))) >>> 2;
        troch = 16'(32'(s) + t);
    endfunction

    logic [7:0] r_theta1_base, r_theta2_base, r_theta_d2_base, r_theta_rip_base, r_theta_rip2_base, r_theta3_base, r_theta3;
    logic [7:0] r_theta1, r_theta2, r_theta_d2, r_theta_rip, r_theta_rip2;
    logic [7:0] r_theta1_d1, r_theta2_d1, r_theta_d2_d1, r_theta_rip_d1, r_theta_rip2_d1, r_theta3_d1;
    logic signed [15:0] sin1, cos1, sin2, cos2, sin1_comb, cos1_comb, sin2_comb, cos2_comb;
    logic signed [15:0] sin_d2, cos_d2, sin_d2_comb, cos_d2_comb;
    logic signed [15:0] sin_rip_comb, cos_rip_comb, sin_rip, cos_rip;
    logic signed [15:0] sin_rip2_comb, cos_rip2_comb, sin_rip2, cos_rip2;
    logic signed [15:0] sin3, cos3, sin3_comb, cos3_comb, cos3_s;
    logic signed [15:0] caust_h, caust_gx, caust_gz;
    logic signed [15:0] r_s2t, r_s3t, s2t_c3, s3t_c3;
    logic [7:0]         r_wb_c3;
    logic signed [15:0] r_wave_h, r_caust_h, r_height_base, r_height_seabed, r_pos_y_c3, r_pos_y_c3_d2;
    logic signed [15:0] r_caust_h_d1, r_height_base_d1, r_height_seabed_d1;
    logic signed [15:0] r_troch1_c3b, r_troch_d2_c3b, r_g_sum_c3b, r_dune_base_c3b, r_h_sum_c3b, r_dy_g_sat_c3d, dy_g_sat_c3c;
    logic signed [15:0] r_dune_h_d1, r_dune_h_d2, r_dune_h_d3;
    logic signed [15:0] r_wall_h_c3, r_wall_h_c3_d1, r_wall_h_c3_d2, r_wall_h_c3_d3;
    logic signed [15:0] r_wall_dist_c3, r_wall_dist_c3_d1, r_wall_dist_c3_d2, r_wall_dist_c3_d3;
    logic               r_uw_c3, r_uw_c3_d1;
    logic signed [15:0] wave_h, cos2_s, rip_w, rip2_w;
    logic signed [15:0] r_dune_h, r_dune_gx, r_dune_gz;
    logic signed [15:0] dune_h_c2, dune_gx_c2, dune_gz_c2;
    logic [2:0]  wave_tier_c2;
    logic [1:0] r_water_foam_gm;
    logic [2:0]  lip_pipe [0:8];
    logic signed [15:0] r_u_b_c1, r_sw_u_c1, r_wall_h_c1, r_wall_gx_c1, r_wall_gz_c1, r_wall_dist_c1;
    logic signed [15:0] r_water_rad_m256, r_m_z_c1;
    logic               r_zw_neg_c1, r_sw_neg_c1, r_xp_sign_c1, r_ax_ok_c1;
    logic signed [15:0] r_bell_b_c2, r_sw_bell_c2, r_u_b_c2, r_sw_u_c2;
    logic signed [15:0] r_wall_h_c2, r_wall_gx_c2, r_wall_gz_c2, r_wall_dist_c2;
    logic               r_zw_neg_c2, r_sw_neg_c2, r_xp_sign_c2, r_ax_ok_c2;
    logic signed [15:0] u_b_c0, sw_z_c0, sw_tx_c0, wall_ax_r_c0, wall_az_r_c0, wall_px_c0, wall_pz_c0;
    logic               sw_on_c0, wall_ax_lt_c0, wall_ax_in_c0;
    logic signed [15:0] r_sw_z_c0d, r_sw_tx_c0d, r_wall_ax_r_c0d, r_wall_az_r_c0d, r_wall_px_c0d, r_wall_pz_c0d;
    logic               r_sw_on_c0d, r_wall_ax_lt_c0d, r_wall_ax_in_c0d;
    logic signed [15:0] hp_u_c0, hp_dx_c0, hp_dz_c0, r_hp_u_c0d, r_hp_dx_c0d, r_hp_dz_c0d, r_hp_u_c1, r_hp_dx_c1, r_hp_dz_c1, r_hp_h_c2, r_hp_gx_c2;
    logic               hp_in_c0, hp_neg_c0, r_hp_in_c0d, r_hp_neg_c0d, r_hp_in_c1, r_hp_neg_c1;
    logic signed [15:0] r_h_sum_c3, r_dune_base_c3, dune_base_c2, h_sum_c2;
    logic [4:0] r_g_k [0:2];
    logic               zw_neg_c0, sw_neg_c0, xp_sign_c0, ax_ok_c0;
    logic signed [15:0] bell_b_c1, sw_bell_c1;
    logic signed [15:0] ramp_al_c0, ramp_lt_c0, r_ramp_al_c0d, r_ramp_lt_c0d;
    logic               ramp_diag_c0, r_ramp_diag_c0d;
    logic signed [15:0] ramp_pa_c1_comb, ramp_pl_c1_comb, r_ramp_pa_c1, r_ramp_pl_c1;
    logic signed [15:0] bell_ramp_c1, r_bell_ramp_c2;
    logic               ramp_neg_c1_comb, r_ramp_neg_c1, r_ramp_neg_c2;
    logic signed [15:0] arc_al_c0, arc_lt_c0, r_arc_al_c0d, r_arc_lt_c0d;
    logic               arc_diag_c0, r_arc_diag_c0d;
    logic signed [15:0] u_arc_c1_comb, r_u_arc_c1, r_u_arc_c2;
    logic signed [15:0] bell_arc_c1, r_bell_arc_c2;
    logic               arc_neg_c1_comb, r_arc_neg_c1, r_arc_neg_c2;
    logic signed [15:0] u_along_cA [0:2];
    logic signed [15:0] l32_cA [0:2];
    logic signed [15:0] crest_u_b [0:2];
    logic               sgn_cA [0:2];
    logic               region_ok_cA [0:2];
    logic signed [15:0] r_u_along_cA [0:2];
    logic signed [15:0] r_l32_cA [0:2];
    logic               r_sgn_cA [0:2];
    logic               r_region_ok_cA [0:2];
    logic signed [15:0] bell_c1 [0:2];
    logic signed [15:0] r_u_c1 [0:2], r_bell_c2 [0:2], r_u_c2 [0:2];
    logic               r_sgn_c1 [0:2], r_sgn_c2 [0:2];
    logic signed [31:0] dune_dz_c1b, dune_r2_c1b;
    logic signed [31:0] dune_ax32_c1b, dune_az32_c1b;
    logic signed [31:0] dune_prod_c1b, dune_val_c1b, dune_gx32_c1b, dune_gz32_c1b;
    logic signed [15:0] dune_d1_c1;
    logic signed [31:0] dune_dz_c1, dune_r2_c1;
    logic signed [31:0] dune_prod_c1, dune_val_c1;
    logic signed [15:0] ground_y0 = 16'shFF00; // -1.0
    logic signed [15:0] d_ground;
    logic signed [15:0] grad_x, grad_y, grad_z;
    logic signed [15:0] grad_x_pipe [0:10], grad_y_pipe [0:10], grad_z_pipe [0:10];
    logic [2:0] mat_id_out_comb;
    logic [7:0] wave_blend_c1;
    logic [7:0] wave_blend_pipe [0:12];

    // Cycle 0: octagonal horizontal radius centered at Sanctuary Lake (0, +36.0 = +9216)
    always_comb begin
        logic signed [17:0] ax_r, wz_r, awz_r, wr_r;
        ax_r  = (pos_x_in < 16'sd0) ? -18'(pos_x_in) : 18'(pos_x_in);
        wz_r  = 18'(pos_z_in) - 18'sd9216;
        awz_r = (wz_r < 18'sd0) ? -wz_r : wz_r;
        wr_r  = (ax_r > awz_r) ? (ax_r + (awz_r >>> 1)) : (awz_r + (ax_r >>> 1));
        world_radius_c0 = (wr_r > 18'sd32767) ? 16'sh7FFF : 16'(wr_r);
    end

    // Cycle 1: material & shore depth ramp (preventing water from flooding Zone 0 south of z=4352)
    always_comb begin
        logic signed [15:0] z_margin_c1;
        depth_c1 = water_radius - r_world_radius;
        z_margin_c1 = pos_z[0] - 16'sd5632;
        if (z_margin_c1 < depth_c1) depth_c1 = z_margin_c1;

        if (depth_c1 <= 16'sh0000) begin
            wave_blend_c1 = 8'd0;
        end else if (depth_c1 >= 16'sh0200) begin
            wave_blend_c1 = 8'd255;
        end else begin
            wave_blend_c1 = depth_c1[8:1];
        end

        if (abs(depth_c1) < 16'sh0008 && pos_z[0] > 16'sd5624 && pos_y[0] < 16'sh0280) begin
            mat_id_out_comb = 3'd2;
        end else if (depth_c1 > 16'sh0000 && pos_y[0] < 16'sh0280) begin
            mat_id_out_comb = 3'd1;
        end else begin
            mat_id_out_comb = 3'd3;
        end

        dune_d1_c1 = 16'sd0;
    end

    // Cycle 0 (0 DSP): compute normalized dune/wave/wall coordinates from pos_x_in/pos_z_in
    always_comb begin
        logic [7:0] xp_b, xt_b;
        logic signed [15:0] zw_b, azw_b, ax_b, sw_z, sw_az, sw_tx, sw_u_raw;
        logic signed [15:0] Kc0, Kc1, Kc2;
        Kc0 = 16'sd0    - 16'($signed({7'd0, wave_phase}) <<< 3);
        Kc1 = 16'sd1365 - 16'($signed({7'd0, wave_phase}) <<< 3);
        Kc2 = 16'sd2730 - 16'($signed({7'd0, wave_phase}) <<< 3);
        xp_b = pos_x_in[10:3];
        xt_b = {1'b0, (xp_b[7] ? ~xp_b[6:0] : xp_b[6:0])};
        zw_b = pos_z_in - 16'sd4096 + ($signed({8'd0, xt_b}) - 16'sd64);
        azw_b = (zw_b < 16'sd0) ? -zw_b : zw_b;
        ax_b = (pos_x_in < 16'sd0) ? -pos_x_in : pos_x_in;

        xp_sign_c0 = xp_b[7];
        zw_neg_c0  = (zw_b < 16'sd0);
        ax_ok_c0 = (ax_b < 16'sd8960);
        if (zw_b < 16'sd0) begin
            u_b_c0 = (azw_b >= 16'sd2048) ? 16'sd256 : (azw_b >>> 3);
        end else begin
            u_b_c0 = (azw_b >= 16'sd1536) ? 16'sd256 : ((azw_b >>> 3) + (azw_b >>> 5) + (azw_b >>> 7));
        end
        if (ax_b > 16'sd8448) begin
            logic signed [15:0] ax_ov;
            ax_ov  = ax_b - 16'sd8448;
            u_b_c0 = u_b_c0 + ((ax_ov >= 16'sd512) ? 16'sd256 : (ax_ov >>> 1));
        end
        if (u_b_c0 > 16'sd256) u_b_c0 = 16'sd256;

        sw_z_c0   = pos_z_in + 16'sd2048 + ($signed({8'd0, xt_b}) - 16'sd64);
        sw_on_c0  = (pos_z_in < 16'sd4352);
        sw_neg_c0 = sw_on_c0 && (sw_z_c0 < 16'sd0);
        if (ax_b <= 16'sd5120) begin
            sw_tx_c0 = 16'sd256;
        end else if (ax_b >= 16'sd7168) begin
            sw_tx_c0 = 16'sd0;
        end else begin
            sw_tx_c0 = 16'sd256 - ((ax_b - 16'sd5120) >>> 3);
        end

        hp_dx_c0  = abs(pos_x_in + 16'sd23552);
        hp_dz_c0  = abs(pos_z_in - 16'sd9216);
        hp_u_c0   = (hp_dx_c0 < 16'sd1024) ? (hp_dx_c0 >>> 2) : 16'sd256;
        hp_in_c0  = (hp_dx_c0 < 16'sd1536 && hp_dz_c0 < 16'sd2048);
        hp_neg_c0 = (pos_x_in < -16'sd23552);

        begin
            wall_ax_r_c0  = abs(ax_b - 16'sd8704);
            wall_az_r_c0  = abs(pos_z_in + 16'sd9728);
            wall_px_c0    = pos_x_in;
            wall_pz_c0    = pos_z_in;
            wall_ax_lt_c0 = (ax_b < 16'sd8704);
            wall_ax_in_c0 = (ax_b < 16'sd9472);
            begin
                logic signed [15:0] rsx, rsz, rdx, rdz, rx_t, rz_t, rlx_t, rlz_t;
                logic signed [17:0] r_al_raw, r_lt_raw, r_lt_abs0;
                case (ramp_dir)
                    3'd0:    begin rsx =  16'sd1; rsz =  16'sd0; end
                    3'd1:    begin rsx = -16'sd1; rsz =  16'sd0; end
                    3'd2:    begin rsx =  16'sd0; rsz =  16'sd1; end
                    3'd3:    begin rsx =  16'sd0; rsz = -16'sd1; end
                    3'd4:    begin rsx =  16'sd1; rsz =  16'sd1; end
                    3'd5:    begin rsx =  16'sd1; rsz = -16'sd1; end
                    3'd6:    begin rsx = -16'sd1; rsz =  16'sd1; end
                    default: begin rsx = -16'sd1; rsz = -16'sd1; end
                endcase
                rdx = pos_x_in - ramp_x;
                rdz = pos_z_in - ramp_z;
                rx_t  = (rsx == 16'sd0) ? 16'sd0 : ((rsx > 16'sd0) ? rdx : -rdx);
                rz_t  = (rsz == 16'sd0) ? 16'sd0 : ((rsz > 16'sd0) ? rdz : -rdz);
                rlx_t = (rsz == 16'sd0) ? 16'sd0 : ((rsz > 16'sd0) ? -rdx : rdx);
                rlz_t = (rsx == 16'sd0) ? 16'sd0 : ((rsx > 16'sd0) ? rdz : -rdz);
                r_al_raw = 18'(rx_t) + 18'(rz_t);
                r_lt_raw = 18'(rlx_t) + 18'(rlz_t);
                r_lt_abs0 = (r_lt_raw < 18'sd0) ? -r_lt_raw : r_lt_raw;
                ramp_diag_c0 = (rsx != 16'sd0) && (rsz != 16'sd0);
                ramp_al_c0 = (r_al_raw > 18'sd4096) ? 16'sd4096 : ((r_al_raw < -18'sd4096) ? -16'sd4096 : 16'(r_al_raw));
                ramp_lt_c0 = (r_lt_abs0 > 18'sd4096) ? 16'sd4096 : 16'(r_lt_abs0);

                begin
                    logic signed [15:0] asx, asz, adx_s, adz_s, ax_t, az_t, alx_t, alz_t;
                    logic signed [17:0] a_al_raw, a_lt_raw, a_lt_abs0;
                    case (arc_dir)
                        3'd0:    begin asx =  16'sd1; asz =  16'sd0; end
                        3'd1:    begin asx = -16'sd1; asz =  16'sd0; end
                        3'd2:    begin asx =  16'sd0; asz =  16'sd1; end
                        3'd3:    begin asx =  16'sd0; asz = -16'sd1; end
                        3'd4:    begin asx =  16'sd1; asz =  16'sd1; end
                        3'd5:    begin asx =  16'sd1; asz = -16'sd1; end
                        3'd6:    begin asx = -16'sd1; asz =  16'sd1; end
                        default: begin asx = -16'sd1; asz = -16'sd1; end
                    endcase
                    adx_s = pos_x_in - arc_x;
                    adz_s = pos_z_in - arc_z;
                    ax_t  = (asx == 16'sd0) ? 16'sd0 : ((asx > 16'sd0) ? adx_s : -adx_s);
                    az_t  = (asz == 16'sd0) ? 16'sd0 : ((asz > 16'sd0) ? adz_s : -adz_s);
                    alx_t = (asz == 16'sd0) ? 16'sd0 : ((asz > 16'sd0) ? -adx_s : adx_s);
                    alz_t = (asx == 16'sd0) ? 16'sd0 : ((asx > 16'sd0) ? adz_s : -adz_s);
                    a_al_raw = 18'(ax_t) + 18'(az_t);
                    a_lt_raw = 18'(alx_t) + 18'(alz_t);
                    a_lt_abs0 = (a_lt_raw < 18'sd0) ? -a_lt_raw : a_lt_raw;
                    arc_diag_c0 = (asx != 16'sd0) && (asz != 16'sd0);
                    arc_al_c0 = (a_al_raw > 18'sd4096) ? 16'sd4096 : ((a_al_raw < -18'sd4096) ? -16'sd4096 : 16'(a_al_raw));
                    arc_lt_c0 = (a_lt_abs0 > 18'sd4096) ? 16'sd4096 : 16'(a_lt_abs0);
                end
            end
        end

        for (int k = 0; k < 3; k++) begin
            logic [2:0] hk;
            logic signed [15:0] sx, sz, term_x, term_z;
            logic signed [17:0] z_lake, term_lx, term_lz, praw, p32, l32_raw, l32_abs, l32_sc, s32;
            logic signed [12:0] s32m, d32;

            hk = (k == 0) ? crest_h0 : ((k == 1) ? crest_h1 : crest_h2);
            case (hk)
                3'd0:    begin sx =  16'sd1; sz =  16'sd0; end
                3'd1:    begin sx = -16'sd1; sz =  16'sd0; end
                3'd2:    begin sx =  16'sd0; sz =  16'sd1; end
                3'd3:    begin sx =  16'sd0; sz = -16'sd1; end
                3'd4:    begin sx =  16'sd1; sz =  16'sd1; end
                3'd5:    begin sx =  16'sd1; sz = -16'sd1; end
                3'd6:    begin sx = -16'sd1; sz =  16'sd1; end
                default: begin sx = -16'sd1; sz = -16'sd1; end
            endcase

            z_lake  = 18'(pos_z_in) - 18'sd9216;
            term_x  = (sx == 16'sd0) ? 16'sd0 : ((sx > 16'sd0) ? pos_x_in : -pos_x_in);
            term_z  = (sz == 16'sd0) ? 16'sd0 : ((sz > 16'sd0) ? pos_z_in : -pos_z_in);
            praw    = 18'(term_x) + 18'(term_z);
            term_lx = (sz == 16'sd0) ? 18'sd0 : ((sz > 16'sd0) ? -18'(pos_x_in) : 18'(pos_x_in));
            term_lz = (sx == 16'sd0) ? 16'sd0 : ((sx > 16'sd0) ? z_lake : -z_lake);
            l32_raw = term_lx + term_lz + ((k == 1) ? -18'sd1024 : ((k == 2) ? 18'sd1024 : 18'sd0));
            l32_abs = (l32_raw < 18'sd0) ? -l32_raw : l32_raw;

            if ((sx != 16'sd0) && (sz != 16'sd0)) begin
                p32    = (praw    >>> 1) + (praw    >>> 2);
                l32_sc = (l32_abs >>> 1) + (l32_abs >>> 2);
            end else begin
                p32    = praw;
                l32_sc = l32_abs;
            end

            s32  = p32 + 18'((k == 0) ? Kc0 : ((k == 1) ? Kc1 : Kc2));
            s32m = 13'(s32[11:0]) - 13'sd2048;
            d32  = (s32m > 0) ? ((s32m >>> 2) + (s32m >>> 4)) : ((-s32m) >>> 2);

            u_along_cA[k]   = 16'(d32);
            l32_cA[k]       = (l32_sc > 18'sd16384) ? 16'sd16384 : 16'(l32_sc);
            region_ok_cA[k] = (water_radius > 16'sh0600);
            sgn_cA[k]       = (s32m < 0);
        end
    end

    always_comb begin
        logic signed [15:0] m_rad, m_z, edge_margin, edge_off, ext_len, t0_base, t1_base;
        m_rad       = r_water_rad_m256 - r_world_radius;
        m_z         = r_m_z_c1;
        edge_margin = (m_rad < m_z) ? m_rad : m_z;
        if (edge_margin <= 16'sd0)         edge_off = 16'sd256;
        else if (edge_margin >= 16'sd1024) edge_off = 16'sd0;
        else                               edge_off = 16'sd256 - (edge_margin >>> 2);

        ext_len = $signed({5'd0, wave_ext, 7'd0});
        t0_base = water_radius >>> 3;
        t1_base = water_radius >>> 2;

        for (int k = 0; k < 3; k++) begin
            logic signed [15:0] t0_k, t1_k, d_lt, Ssum, off_lat, u_sum;
            t0_k    = (k[1:0] == wave_ext_id) ? (t0_base + ext_len) : t0_base;
            t1_k    = (k[1:0] == wave_ext_id) ? (t1_base + ext_len) : t1_base;
            d_lt    = r_l32_cA[k] - t0_k;
            Ssum    = (d_lt >>> 3) + (d_lt >>> 5) + (d_lt >>> 6);
            off_lat = (r_l32_cA[k] <= t0_k) ? 16'sd0 : ((r_l32_cA[k] >= t1_k) ? 16'sd256 : Ssum);
            u_sum   = r_u_along_cA[k] + off_lat + edge_off;
            crest_u_b[k] = r_region_ok_cA[k] ? ((u_sum > 16'sd256) ? 16'sd256 : u_sum) : 16'sd256;
        end
    end

    always_comb begin
        logic signed [15:0] a_ua, a_ul, a_usum;
        logic signed [15:0] r_al_c1, r_lt_c1, r_lt_abs1, a_al_c1, a_lt_c1, a_lt_abs1;
        r_al_c1 = r_ramp_diag_c0d ? ((r_ramp_al_c0d >>> 1) + (r_ramp_al_c0d >>> 2)) : r_ramp_al_c0d;
        r_lt_c1 = r_ramp_diag_c0d ? ((r_ramp_lt_c0d >>> 1) + (r_ramp_lt_c0d >>> 2)) : r_ramp_lt_c0d;
        ramp_neg_c1_comb = (r_al_c1 < 16'sd0);
        if (ramp_h == 8'd0 || r_al_c1 <= -16'sd512 || r_al_c1 >= 16'sd128)
            ramp_pa_c1_comb = 16'sd0;
        else if (r_al_c1 <= 16'sd0)
            ramp_pa_c1_comb = (r_al_c1 + 16'sd512) >>> 1;
        else
            ramp_pa_c1_comb = 16'sd256 - (r_al_c1 <<< 1);

        if (ramp_h == 8'd0 || r_lt_c1 >= 16'sd352)
            ramp_pl_c1_comb = 16'sd0;
        else if (r_lt_c1 <= 16'sd224)
            ramp_pl_c1_comb = 16'sd256;
        else
            ramp_pl_c1_comb = 16'sd256 - ((r_lt_c1 - 16'sd224) <<< 1);

        a_al_c1 = r_arc_diag_c0d ? ((r_arc_al_c0d >>> 1) + (r_arc_al_c0d >>> 2)) : r_arc_al_c0d;
        a_lt_c1 = r_arc_diag_c0d ? ((r_arc_lt_c0d >>> 1) + (r_arc_lt_c0d >>> 2)) : r_arc_lt_c0d;
        arc_neg_c1_comb = (a_al_c1 < 16'sd0);
        if (a_al_c1 < 16'sd0)
            a_ua = ((-a_al_c1) >= 16'sd384) ? 16'sd256 : (((-a_al_c1) >>> 1) + ((-a_al_c1) >>> 3) + ((-a_al_c1) >>> 4));
        else
            a_ua = (a_al_c1 >= 16'sd1536) ? 16'sd256 : ((a_al_c1 >>> 3) + (a_al_c1 >>> 5) + (a_al_c1 >>> 6));
        a_ul   = (a_lt_c1 >= 16'sd384) ? 16'sd256 : ((a_lt_c1 >>> 1) + (a_lt_c1 >>> 3) + (a_lt_c1 >>> 4));
        a_usum = a_ua + a_ul;
        u_arc_c1_comb = (arc_depth == 8'd0 || a_usum > 16'sd256) ? 16'sd256 : a_usum;
    end

    // Cycle 1 (1 DSP): bell = 256 - u^2
    always_comb begin
        logic signed [15:0] u2_b, sw_u2;
        u2_b       = 16'((32'(r_u_b_c1) * 32'(r_u_b_c1)) >>> 8);
        bell_b_c1  = 16'sd256 - u2_b;
        sw_u2      = 16'((32'(r_sw_u_c1) * 32'(r_sw_u_c1)) >>> 8);
        sw_bell_c1 = 16'sd256 - sw_u2;
        bell_ramp_c1 = 16'((32'(r_ramp_pa_c1) * 32'(r_ramp_pl_c1)) >>> 8);
        bell_arc_c1  = 16'sd256 - 16'((32'(r_u_arc_c1)  * 32'(r_u_arc_c1))  >>> 8);
        for (int k = 0; k < 3; k++) begin
            bell_c1[k] = 16'sd256 - 16'((18'(r_u_c1[k][8:0]) * 18'(r_u_c1[k][8:0])) >>> 8);
        end
    end

    // Cycle 2 (1 DSP): b2 = bell^2, gradients, sum -> registered into r_dune_* at Cycle 3
    always_comb begin
        logic signed [15:0] b2_b, sw_b2, dh_raw, gz_raw, sw_h, sw_gz, ub_prod, sw_prod;
        logic signed [15:0] b2_k, h_k, hs_k, scaled_k, prod_k, sg_k, sg_base, sg_scaled;
        logic signed [15:0] h_sum, gz_sum, gx_sum;
        logic [2:0] hk;
        logic [4:0] g_k;
        logic signed [15:0] sx, sz;
        b2_b    = 16'((32'(r_bell_b_c2) * 32'(r_bell_b_c2)) >>> 8);
        ub_prod = 16'((32'(r_u_b_c2) * 32'(r_bell_b_c2)) >>> 8);
        if (b2_b > 16'sd0 && r_ax_ok_c2) begin
            dh_raw = b2_b <<< 2;
            gz_raw = r_zw_neg_c2 ? (ub_prod + (ub_prod >>> 1)) : -(ub_prod <<< 1);
        end else begin
            dh_raw = 16'sd0;
            gz_raw = 16'sd0;
        end

        sw_b2   = 16'((32'(r_sw_bell_c2) * 32'(r_sw_bell_c2)) >>> 8);
        sw_prod = 16'((32'(r_sw_u_c2) * 32'(r_sw_bell_c2)) >>> 9);
        if (sw_b2 > 16'sd0) begin
            sw_h  = sw_b2 + (sw_b2 >>> 1) + (sw_b2 >>> 2);
            sw_gz = r_sw_neg_c2 ? sw_prod : -sw_prod;
        end else begin
            sw_h  = 16'sd0;
            sw_gz = 16'sd0;
        end

        h_sum  = 16'sd0;
        gz_sum = 16'sd0;
        gx_sum = 16'sd0;
        for (int k = 0; k < 3; k++) begin
            hk = (k == 0) ? crest_h0 : ((k == 1) ? crest_h1 : crest_h2);
            case (hk)
                3'd0:    begin sx =  16'sd1; sz =  16'sd0; end
                3'd1:    begin sx = -16'sd1; sz =  16'sd0; end
                3'd2:    begin sx =  16'sd0; sz =  16'sd1; end
                3'd3:    begin sx =  16'sd0; sz = -16'sd1; end
                3'd4:    begin sx =  16'sd1; sz =  16'sd1; end
                3'd5:    begin sx =  16'sd1; sz = -16'sd1; end
                3'd6:    begin sx = -16'sd1; sz =  16'sd1; end
                default: begin sx = -16'sd1; sz = -16'sd1; end
            endcase
            b2_k = 16'((32'(r_bell_c2[k]) * 32'(r_bell_c2[k])) >>> 8);
            h_k  = b2_k <<< 1;
            g_k  = r_g_k[k];
            scaled_k = (g_k[4] ? h_k : (g_k[3] ? (h_k >>> 1) : (g_k[2] ? (h_k >>> 2) : 16'sd0)))
                     + (g_k[1] ? (h_k >>> 3) : 16'sd0);
            prod_k = 16'((32'(r_u_c2[k]) * 32'(r_bell_c2[k])) >>> 8);
            sg_k = r_sgn_c2[k] ? prod_k : -prod_k;
            sg_scaled = g_k[4] ? sg_k : (g_k[3] ? (sg_k >>> 1) : (g_k[2] ? (sg_k >>> 2) : 16'sd0));
            if (sz < 16'sd0)      gz_sum += -sg_scaled;
            else if (sz > 16'sd0) gz_sum += sg_scaled;
            if (sx < 16'sd0)      gx_sum += -sg_scaled;
            else if (sx > 16'sd0) gx_sum += sg_scaled;
            h_sum += scaled_k;
        end

        begin
            logic signed [15:0] rh_add, rg_mag, r_sg, rsx2, rsz2, r_gx, r_gz;
            logic signed [15:0] a_base, a_carve, a_gx, a_gz, asx2, asz2, a_gmag;
            case (ramp_dir)
                3'd0:    begin rsx2 =  16'sd1; rsz2 =  16'sd0; end
                3'd1:    begin rsx2 = -16'sd1; rsz2 =  16'sd0; end
                3'd2:    begin rsx2 =  16'sd0; rsz2 =  16'sd1; end
                3'd3:    begin rsx2 =  16'sd0; rsz2 = -16'sd1; end
                3'd4:    begin rsx2 =  16'sd1; rsz2 =  16'sd1; end
                3'd5:    begin rsx2 =  16'sd1; rsz2 = -16'sd1; end
                3'd6:    begin rsx2 = -16'sd1; rsz2 =  16'sd1; end
                default: begin rsx2 = -16'sd1; rsz2 = -16'sd1; end
            endcase
            case (arc_dir)
                3'd0:    begin asx2 =  16'sd1; asz2 =  16'sd0; end
                3'd1:    begin asx2 = -16'sd1; asz2 =  16'sd0; end
                3'd2:    begin asx2 =  16'sd0; asz2 =  16'sd1; end
                3'd3:    begin asx2 =  16'sd0; asz2 = -16'sd1; end
                3'd4:    begin asx2 =  16'sd1; asz2 =  16'sd1; end
                3'd5:    begin asx2 =  16'sd1; asz2 = -16'sd1; end
                3'd6:    begin asx2 = -16'sd1; asz2 =  16'sd1; end
                default: begin asx2 = -16'sd1; asz2 = -16'sd1; end
            endcase
            rh_add  = (ramp_h != 8'd0 && r_bell_ramp_c2 > 16'sd0) ? (
                        (ramp_h[7] ? (r_bell_ramp_c2 >>> 1) : 16'sd0) +
                        (ramp_h[6] ? (r_bell_ramp_c2 >>> 2) : 16'sd0) +
                        (ramp_h[5] ? (r_bell_ramp_c2 >>> 3) : 16'sd0) +
                        (ramp_h[4] ? (r_bell_ramp_c2 >>> 4) : 16'sd0)
                      ) : 16'sd0;
            rg_mag  = (ramp_h != 8'd0 && r_bell_ramp_c2 > 16'sd0) ? $signed({9'd0, ramp_h[7:1]}) : 16'sd0;
            r_sg    = r_ramp_neg_c2 ? (rg_mag >>> 1) : -rg_mag;
            r_gx    = (rsx2 == 16'sd0) ? 16'sd0 : ((rsx2 > 16'sd0) ? r_sg : -r_sg);
            r_gz    = (rsz2 == 16'sd0) ? 16'sd0 : ((rsz2 > 16'sd0) ? r_sg : -r_sg);

            a_base  = r_bell_arc_c2 + (r_bell_arc_c2 >>> 2);
            a_carve = (arc_depth != 8'd0 && r_bell_arc_c2 > 16'sd0) ? (
                        (arc_depth[7] ?  a_base        : 16'sd0) +
                        (arc_depth[6] ? (a_base >>> 1) : 16'sd0) +
                        (arc_depth[5] ? (a_base >>> 2) : 16'sd0)
                      ) : 16'sd0;
            a_gmag  = (arc_depth != 8'd0 && r_bell_arc_c2 > 16'sd0 && r_arc_neg_c2) ? (r_bell_arc_c2 >>> 1) : 16'sd0;
            a_gx    = (asx2 == 16'sd0) ? 16'sd0 : ((asx2 > 16'sd0) ? -a_gmag : a_gmag);
            a_gz    = (asz2 == 16'sd0) ? 16'sd0 : ((asz2 > 16'sd0) ? -a_gmag : a_gmag);

            dune_base_c2 = dh_raw + sw_h + r_wall_h_c2 + rh_add - a_carve + r_hp_h_c2;
            h_sum_c2     = h_sum;
            dune_gz_c2   = gz_raw + sw_gz + r_wall_gz_c2 + gz_sum + r_gz + a_gz;
            dune_gx_c2 = (r_xp_sign_c2 ? -((gz_raw + sw_gz) >>> 3) : ((gz_raw + sw_gz) >>> 3)) + r_wall_gx_c2 + gx_sum + r_gx + a_gx + r_hp_gx_c2;
        end
        wave_tier_c2 = (h_sum <= 16'sd0) ? 3'd0 : (h_sum >= 16'sd510) ? 3'd7 : (h_sum >= 16'sd416) ? 3'd6 : h_sum[8:6];
    end

    // Cycle 2: LUT lookup from registered r_theta1 (static base) / r_theta2 (animated ocean swell)
    lut_sincos heightfield1 (
        .theta  (r_theta1_d1),
        .sin_out(sin1_comb),
        .cos_out(cos1_comb)
    );

    lut_sincos heightfield2 (
        .theta  (r_theta2_d1),
        .sin_out(sin2_comb),
        .cos_out(cos2_comb)
    );

    lut_sincos heightfield3 (
        .theta  (r_theta3_d1),
        .sin_out(sin3_comb),
        .cos_out(cos3_comb)
    );

    // 2nd static crossed dune wave (breaks up 1D sand ridges)
    lut_sincos heightfield_dune2 (
        .theta  (r_theta_d2_d1),
        .sin_out(sin_d2_comb),
        .cos_out(cos_d2_comb)
    );

    // High-frequency normal-only micro-ripple (turbulent water & wind-rippled sand)
    lut_sincos heightfield_ripple (
        .theta  (r_theta_rip_d1),
        .sin_out(sin_rip_comb),
        .cos_out(cos_rip_comb)
    );

    lut_sincos heightfield_ripple2 (
        .theta  (r_theta_rip2_d1),
        .sin_out(sin_rip2_comb),
        .cos_out(cos_rip2_comb)
    );

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_world_radius <= 16'sh0000;
            r_theta1_base    <= 8'd0;
            r_theta2_base    <= 8'd0;
            r_theta_d2_base  <= 8'd0;
            r_theta_rip_base <= 8'd0;
            r_theta_rip2_base <= 8'd0;
            r_theta3_base <= 8'd0;
            r_theta1         <= 8'd0;
            r_theta2         <= 8'd0;
            r_theta_d2       <= 8'd0;
            r_theta_rip      <= 8'd0;
            r_theta_rip2     <= 8'd0;
            r_theta3      <= 8'd0;
            sin1    <= 16'sh0000;
            cos1    <= 16'sh0100;
            sin2    <= 16'sh0000;
            cos2    <= 16'sh0100;
            sin_d2  <= 16'sh0000;
            cos_d2  <= 16'sh0100;
            sin_rip <= 16'sh0000;
            cos_rip <= 16'sh0100;
            sin_rip2 <= 16'sh0000;
            cos_rip2 <= 16'sh0100;
            sin3 <= 16'sh0000;
            cos3 <= 16'sh0100;

            for (int i = 0; i < 10; i++) begin
                grad_x_pipe[i] <= 16'sh0000;
                grad_y_pipe[i] <= 16'sh0000;
                grad_z_pipe[i] <= 16'sh0000;
                d_ground_pipe[i] <= 16'sh0000;
            end
            for (int i = 0; i < 12; i++) begin
                mat_id_out_pipe[i] <= 3'd0;
                wave_blend_pipe[i] <= 8'd0;
            end
        end else begin
            // Cycle 1 registers
            r_world_radius   <= world_radius_c0;
            r_water_rad_m256 <= water_radius - 16'sd256;
            r_m_z_c1         <= pos_z_in - 16'sd5888;
            r_theta1_base    <= pos_x_in[10:3] + pos_z_in[11:4];
            r_theta2_base    <= pos_z_in[9:2]  - pos_x_in[9:2];
            r_theta_d2_base  <= pos_z_in[11:4] - pos_x_in[10:3];
            r_theta_rip_base  <= {pos_x_in[6:0], 1'b0} - pos_z_in[8:1];
            r_theta_rip2_base <= {pos_z_in[6:0], 1'b0} + pos_x_in[8:1];
            r_theta3_base <= pos_x_in[9:2] + pos_z_in[9:2];

            // Cycle 2 registers (omnidirectional multi-axis lake chop)
            r_theta1           <= r_theta1_base;
            r_theta2           <= r_theta2_base - anim_phase;
            r_theta_d2         <= r_theta_d2_base;
            r_theta_rip        <= (wave_blend_c1 != 8'd0)
                                    ? (r_theta_rip_base  + {2'd0, (r_theta3_base[7] ? ~r_theta3_base[6:1] : r_theta3_base[6:1])} + anim_phase)
                                    : (r_theta_rip_base  + {3'd0, (r_theta2_base[7] ? ~r_theta2_base[6:2] : r_theta2_base[6:2])});
            r_theta_rip2       <= (wave_blend_c1 != 8'd0) ? (r_theta_rip2_base - {2'd0, (r_theta2_base[7] ? ~r_theta2_base[6:1] : r_theta2_base[6:1])} - anim_slow2) : r_theta_rip2_base;
            r_theta3           <= r_theta3_base + anim_slow2;
            mat_id_out_pipe[0] <= mat_id_out_comb;
            wave_blend_pipe[0] <= wave_blend_c1;
            for (int i = 1; i < 12; i++) begin
                mat_id_out_pipe[i] <= mat_id_out_pipe[i-1];
                wave_blend_pipe[i] <= wave_blend_pipe[i-1];
            end

            // Cycle 3 registers (aligned with pos_y[3] and wave_blend_pipe[2])
            sin1    <= sin1_comb;
            cos1    <= cos1_comb;
            sin2    <= sin2_comb;
            cos2    <= cos2_comb;
            sin_d2  <= sin_d2_comb;
            cos_d2  <= cos_d2_comb;
            sin_rip  <= sin_rip_comb;
            cos_rip  <= cos_rip_comb;
            sin_rip2 <= sin_rip2_comb;
            cos_rip2 <= cos_rip2_comb;
            sin3 <= sin3_comb;
            cos3 <= cos3_comb;

            // Cycle 4..14 delay pipes (grad_*: 11 stages from C3; d_ground_pipe: 10 stages from C4)
            grad_x_pipe[0] <= grad_x;
            grad_y_pipe[0] <= grad_y;
            grad_z_pipe[0] <= grad_z;
            d_ground_pipe[0] <= d_ground;

            for (int i = 1; i < 10; i++) begin
                grad_x_pipe[i] <= grad_x_pipe[i-1];
                grad_y_pipe[i] <= grad_y_pipe[i-1];
                grad_z_pipe[i] <= grad_z_pipe[i-1];
            end
            for (int i = 1; i < 10; i++) begin
                d_ground_pipe[i] <= d_ground_pipe[i-1];
            end
        end
    end

    logic [23:0] r_sq_x, r_sq_y, r_sq_z;
    logic [23:0] r_carve_sq_x, r_carve_sq_y, r_carve_sq_z;
    logic [23:0] r_sq_x_d1, r_sq_y_d1, r_sq_z_d1;
    logic [23:0] r_carve_sq_x_d1, r_carve_sq_y_d1, r_carve_sq_z_d1;
    logic        r_in_valid_d1;
    logic [3:0]  r_ray_tag_d1;
    logic        r_in_valid;
    logic [3:0]  r_ray_tag;
    

    always_ff @(posedge clk) begin
        // Cycle 3A -> 3B timing cut registers (splits troch DSPs from wave_h DSP)
        r_s2t           <= s2t_c3;
        r_s3t           <= s3t_c3;
        r_wb_c3         <= wave_blend_pipe[2];
        r_caust_h       <= caust_h;
        r_troch1_c3b    <= troch(sin1, cos1, TROCH_K_DUNE1) >>> 2;
        r_troch_d2_c3b  <= troch(sin_d2, cos_d2, TROCH_K_DUNE2) >>> 3;
        r_g_sum_c3b     <= r_g_sum >>> 3;
        r_dune_base_c3b <= r_dune_base_c3;
        r_h_sum_c3b     <= r_h_sum_c3;
        r_u_b_c0d          <= u_b_c0;
        r_sw_z_c0d         <= sw_z_c0;
        r_sw_tx_c0d        <= sw_tx_c0;
        r_sw_on_c0d        <= sw_on_c0;
        r_hp_u_c0d         <= hp_u_c0;
        r_hp_dx_c0d        <= hp_dx_c0;
        r_hp_dz_c0d        <= hp_dz_c0;
        r_hp_in_c0d        <= hp_in_c0;
        r_hp_neg_c0d       <= hp_neg_c0;
        r_hp_u_c1          <= r_hp_u_c0d;
        r_hp_dx_c1         <= r_hp_dx_c0d;
        r_hp_dz_c1         <= r_hp_dz_c0d;
        r_hp_in_c1         <= r_hp_in_c0d;
        r_hp_neg_c1        <= r_hp_neg_c0d;
        r_wall_ax_r_c0d    <= wall_ax_r_c0;
        r_wall_az_r_c0d    <= wall_az_r_c0;
        r_wall_px_c0d      <= wall_px_c0;
        r_wall_pz_c0d      <= wall_pz_c0;
        r_wall_ax_lt_c0d   <= wall_ax_lt_c0;
        r_wall_ax_in_c0d   <= wall_ax_in_c0;
        r_zw_neg_c0d       <= zw_neg_c0;
        r_sw_neg_c0d       <= sw_neg_c0;
        r_xp_sign_c0d      <= xp_sign_c0;
        r_ax_ok_c0d        <= ax_ok_c0;
        r_u_b_c1           <= r_u_b_c0d;
        if (r_sw_on_c0d) begin
            logic signed [15:0] sw_az1, sw_u_raw1, sw_u_sum1;
            sw_az1    = (r_sw_z_c0d < 16'sd0) ? -r_sw_z_c0d : r_sw_z_c0d;
            sw_u_raw1 = (sw_az1 >= 16'sd1536) ? 16'sd256 : ((sw_az1 >>> 3) + (sw_az1 >>> 5) + (sw_az1 >>> 7));
            sw_u_sum1 = sw_u_raw1 + (16'sd256 - r_sw_tx_c0d);
            r_sw_u_c1 <= (sw_u_sum1 > 16'sd256) ? 16'sd256 : sw_u_sum1;
        end else begin
            r_sw_u_c1 <= 16'sd256;
        end
        begin
            logic signed [15:0] hp_u2, hp_raw, hp_zcap, hp_h1;
            hp_u2   = 16'((18'(r_hp_u_c1[8:0]) * 18'(r_hp_u_c1[8:0])) >>> 8);
            hp_raw  = (r_hp_dx_c1 < 16'sd1024) ? (hp_u2 <<< 1) : (16'sd1536 - r_hp_dx_c1);
            hp_zcap = (r_hp_dz_c1 <= 16'sd1536) ? 16'sd512 : (16'sd2048 - r_hp_dz_c1);
            hp_h1   = (hp_raw < hp_zcap) ? hp_raw : hp_zcap;
            r_hp_h_c2  <= (r_hp_in_c1 && hp_h1 > 16'sd128) ? (hp_h1 - 16'sd128) : 16'sd0;
            r_hp_gx_c2 <= (r_hp_in_c1 && hp_h1 > 16'sd128) ? ((r_hp_dx_c1 < 16'sd1024) ? (r_hp_neg_c1 ? r_hp_u_c1 : -r_hp_u_c1) : (r_hp_neg_c1 ? 16'sd256 : -16'sd256)) : 16'sd0;
        end
        begin
            logic signed [15:0] ew_h1, ew_gx1, s_h1, s_gz1;
            logic signed [15:0] wd_x, wd_zn, wd_zs, wd_ew, wd_s;
            ew_h1 = (r_wall_ax_r_c0d < 16'sd768 && r_wall_pz_c0d < 16'sd4864 && r_wall_pz_c0d > -16'sd10496) ? (16'sd1536 - (r_wall_ax_r_c0d <<< 1)) : 16'sd0;
            if (r_wall_pz_c0d >= 16'sd4352 && r_wall_pz_c0d < 16'sd4864) begin
                logic signed [15:0] nt1;
                nt1 = ((16'sd4864 - r_wall_pz_c0d) <<< 1) + (16'sd4864 - r_wall_pz_c0d);
                if (nt1 < ew_h1) ew_h1 = nt1;
            end
            if (r_wall_pz_c0d > -16'sd10496 && r_wall_pz_c0d < -16'sd9728) begin
                logic signed [15:0] st1;
                st1 = (r_wall_pz_c0d + 16'sd10496) <<< 1;
                if (st1 < ew_h1) ew_h1 = st1;
            end
            ew_gx1 = (r_wall_ax_r_c0d < 16'sd768 && r_wall_pz_c0d < 16'sd4864 && r_wall_pz_c0d > -16'sd10496) ? (r_wall_ax_lt_c0d ? ((r_wall_px_c0d < 16'sd0) ? -16'sd512 : 16'sd512) : ((r_wall_px_c0d < 16'sd0) ? 16'sd512 : -16'sd512)) : 16'sd0;
            s_h1   = (r_wall_az_r_c0d < 16'sd768 && r_wall_ax_in_c0d) ? (16'sd1536 - (r_wall_az_r_c0d <<< 1)) : 16'sd0;
            s_gz1  = (s_h1 > 16'sd0) ? ((r_wall_pz_c0d > -16'sd9728) ? -16'sd512 : 16'sd512) : 16'sd0;
            if (s_h1 > ew_h1) begin
                r_wall_h_c1  <= s_h1;
                r_wall_gx_c1 <= 16'sd0;
                r_wall_gz_c1 <= s_gz1;
            end else begin
                r_wall_h_c1  <= ew_h1;
                r_wall_gx_c1 <= ew_gx1;
                r_wall_gz_c1 <= 16'sd0;
            end
            wd_x  = (r_wall_ax_r_c0d > 16'sd768) ? (r_wall_ax_r_c0d - 16'sd768) : 16'sd0;
            wd_zn = (r_wall_pz_c0d > 16'sd4864) ? (r_wall_pz_c0d - 16'sd4864) : 16'sd0;
            wd_zs = (r_wall_pz_c0d < -16'sd10496) ? (-16'sd10496 - r_wall_pz_c0d) : 16'sd0;
            wd_ew = max2(wd_x, max2(wd_zn, wd_zs));
            wd_s  = max2(r_wall_ax_in_c0d ? 16'sd0 : (abs(r_wall_px_c0d) - 16'sd9472), (r_wall_az_r_c0d > 16'sd768) ? (r_wall_az_r_c0d - 16'sd768) : 16'sd0);
            r_wall_dist_c1 <= min2(wd_ew, wd_s);
        end
        for (int k = 0; k < 3; k++) begin
            logic [8:0] off_ff;
            off_ff = ({1'b0, wave_phase} - 10'(171 * k)) & 10'd511;
            if (off_ff < 9'd64) begin
                r_g_k[k] <= 5'd16 - 5'((off_ff + 9'd3) >>> 2);
            end else if (off_ff < 9'd128) begin
                r_g_k[k] <= 5'((off_ff - 9'd64) >>> 2);
            end else begin
                r_g_k[k] <= 5'd16;
            end
        end
        r_zw_neg_c1  <= r_zw_neg_c0d;
        r_sw_neg_c1  <= r_sw_neg_c0d;
        r_xp_sign_c1 <= r_xp_sign_c0d;
        r_ax_ok_c1   <= r_ax_ok_c0d;
        r_ramp_al_c0d   <= ramp_al_c0;
        r_ramp_lt_c0d   <= ramp_lt_c0;
        r_ramp_diag_c0d <= ramp_diag_c0;
        r_arc_al_c0d    <= arc_al_c0;
        r_arc_lt_c0d    <= arc_lt_c0;
        r_arc_diag_c0d  <= arc_diag_c0;
        r_ramp_neg_c1   <= ramp_neg_c1_comb;
        r_ramp_pa_c1    <= ramp_pa_c1_comb;
        r_ramp_pl_c1    <= ramp_pl_c1_comb;
        r_arc_neg_c1    <= arc_neg_c1_comb;
        r_u_arc_c1      <= u_arc_c1_comb;
        r_bell_ramp_c2  <= bell_ramp_c1;
        r_ramp_neg_c2   <= r_ramp_neg_c1;
        r_bell_arc_c2   <= bell_arc_c1;
        r_u_arc_c2      <= r_u_arc_c1;
        r_arc_neg_c2    <= r_arc_neg_c1;
        for (int k = 0; k < 3; k++) begin
            r_u_along_cA[k]  <= u_along_cA[k];
            r_l32_cA[k]      <= l32_cA[k];
            r_sgn_cA[k]      <= sgn_cA[k];
            r_region_ok_cA[k] <= region_ok_cA[k];
            r_u_c1[k]   <= crest_u_b[k];
            r_sgn_c1[k] <= r_sgn_cA[k];
        end

        r_theta1_d1      <= r_theta1;
        r_theta2_d1      <= r_theta2;
        r_theta_d2_d1    <= r_theta_d2;
        r_theta_rip_d1   <= r_theta_rip;
        r_theta_rip2_d1  <= r_theta_rip2;
        r_theta3_d1      <= r_theta3;

        r_sq_x_d1       <= r_sq_x;
        r_sq_y_d1       <= r_sq_y;
        r_sq_z_d1       <= r_sq_z;
        r_carve_sq_x_d1 <= r_carve_sq_x;
        r_carve_sq_y_d1 <= r_carve_sq_y;
        r_carve_sq_z_d1 <= r_carve_sq_z;
        r_in_valid_d1   <= r_in_valid;
        r_ray_tag_d1    <= r_ray_tag;

        r_bell_b_c2  <= bell_b_c1;
        r_sw_bell_c2 <= sw_bell_c1;
        r_u_b_c2     <= r_u_b_c1;
        r_sw_u_c2    <= r_sw_u_c1;
        r_wall_h_c2    <= r_wall_h_c1;
        r_wall_gx_c2   <= r_wall_gx_c1;
        r_wall_gz_c2   <= r_wall_gz_c1;
        r_wall_dist_c2 <= r_wall_dist_c1;
        r_zw_neg_c2  <= r_zw_neg_c1;
        r_sw_neg_c2  <= r_sw_neg_c1;
        r_xp_sign_c2 <= r_xp_sign_c1;
        r_ax_ok_c2   <= r_ax_ok_c1;
        for (int k = 0; k < 3; k++) begin
            r_bell_c2[k] <= bell_c1[k];
            r_u_c2[k]    <= r_u_c1[k];
            r_sgn_c2[k]  <= r_sgn_c1[k];
        end

        r_dune_base_c3  <= dune_base_c2;
        r_h_sum_c3      <= h_sum_c2;
        r_dune_gx       <= dune_gx_c2;
        r_dune_gz       <= dune_gz_c2;
        lip_pipe[0] <= wave_tier_c2;
        for (int i = 1; i < 9; i++) lip_pipe[i] <= lip_pipe[i-1];
        r_wall_h_c3     <= r_wall_h_c2;
        r_wall_dist_c3  <= r_wall_dist_c2;
        r_height_base   <= 16'sd0;
        r_height_seabed <= height_seabed;
        r_pos_y_c3      <= pos_y[3];
        r_uw_c3         <= underwater_pass_pipe[3];

        r_wave_h           <= wave_h;
        r_caust_h_d1       <= r_caust_h;
        r_height_base_d1   <= ground_y0 + r_troch1_c3b + r_troch_d2_c3b + r_g_sum_c3b + r_dune_base_c3b + r_h_sum_c3b;
        r_height_seabed_d1 <= r_height_seabed;
        r_dune_h_d1        <= r_dune_base_c3 + r_h_sum_c3;
        r_wall_h_c3_d1     <= r_wall_h_c3;
        r_wall_dist_c3_d1  <= r_wall_dist_c3;
        r_pos_y_c3_d1      <= r_pos_y_c3;
        r_uw_c3_d1         <= r_uw_c3;
        r_dune_h_d2       <= r_dune_h_d1;
        r_wall_h_c3_d2    <= r_wall_h_c3_d1;
        r_wall_dist_c3_d2 <= r_wall_dist_c3_d1;
        r_dy_g_sat_c3d    <= dy_g_sat_c3c;
        r_dune_h_d3       <= r_dune_h_d2;
        r_wall_h_c3_d3    <= r_wall_h_c3_d2;
        r_wall_dist_c3_d3 <= r_wall_dist_c3_d2;
        r_pos_y_c3_d2     <= r_pos_y_c3_d1;
    end

    always_comb begin
        logic signed [16:0] swell_sum;
        logic [7:0] c1_p, c2_p, c1_t, c2_t;
        logic signed [15:0] dy_g, caust_cell;
        s2t_c3 = troch(sin2, cos2, TROCH_K_SWELL1);
        s3t_c3 = troch(sin3, cos3, TROCH_K_SWELL2);
        swell_sum = (r_s2t >>> 1) + (r_s3t >>> 1);
        wave_h   = 16'((32'(swell_sum) * 32'($signed({8'd0, r_wb_c3}))) >>> 10);
        cos2_s   = 16'((32'(cos2) * 32'($signed({8'd0, wave_blend_pipe[2]}))) >>> 8);
        cos3_s   = 16'((32'(cos3) * 32'($signed({8'd0, wave_blend_pipe[2]}))) >>> 8);
        rip_w    = (wave_blend_pipe[2] != 8'd0) ? (cos_rip  >>> 1) : (cos_rip  >>> 4);
        rip2_w   = (wave_blend_pipe[2] != 8'd0) ? (cos_rip2 >>> 1) : 16'sh0000;

        c1_p = pos_x[2][8:1] + pos_z[2][9:2] + anim_phase;
        c2_p = pos_z[2][8:1] - pos_x[2][9:2] - {anim_phase[6:0], 1'b0};
        c1_t = {1'b0, (c1_p[7] ? ~c1_p[6:0] : c1_p[6:0])};
        c2_t = {1'b0, (c2_p[7] ? ~c2_p[6:0] : c2_p[6:0])};
        caust_cell = (r_g_sum > 16'sh0000) ? r_g_sum : 16'sh0000;
        caust_h    = (wave_blend_pipe[2] > 8'd128) ? ((caust_cell >>> 3) + (sin_rip >>> 5) + (sin_rip2 >>> 5))
                   : (wave_blend_pipe[2] > 8'd64)  ? ((caust_cell >>> 4) + (sin_rip >>> 6))
                   : (wave_blend_pipe[2] == 8'd0)  ? (sin_rip >>> 6)
                   : 16'sh0000;
        caust_gx   = 16'sh0000;
        caust_gz   = 16'sh0000;

        height        = ground_y0 + (sin1 >>> 1) + (sin_d2 >>> 2);
        height_seabed = ground_y0 + (sin1 >>> 1) + (sin_d2 >>> 2) - 16'sh00C0;
        if (wave_blend_pipe[2] != 8'd0 && !underwater_pass_pipe[3]) begin
            grad_x = caust_cell - (cos2_s >>> 3) + (cos3_s >>> 3) + (rip_w >>> 2) - (r_dune_gx >>> 1);
            grad_y = 16'sh0100;
            grad_z = caust_cell + (cos2_s >>> 3) - (cos3_s >>> 3) + (rip2_w >>> 2) - (r_dune_gz >>> 1);
        end else begin
            grad_x = -((cos1 >>> 1) - (cos_d2 >>> 2) - (cos2_s >>> 2) + (cos3_s >>> 3) + rip_w) - (underwater_pass_pipe[3] ? 16'sd0 : r_dune_gx);
            grad_y = 16'sh0100;
            grad_z = -((cos1 >>> 2) + (cos_d2 >>> 2) + (cos2_s >>> 1) + (cos3_s >>> 4) + rip_w) - (underwater_pass_pipe[3] ? 16'sd0 : r_dune_gz);
        end

        // Cycle 3C: registered wave_h + caust_h -> d_ground (conservative step on steep dunes & slope-4 walls)
        begin
            logic signed [17:0] dy_g18;
            height_c3c   = r_height_base_d1 + r_wave_h + r_caust_h_d1;
            dy_g18       = (r_uw_c3_d1 == 1'b0) ? (18'(r_pos_y_c3_d1) - 18'(height_c3c)) : (18'(r_pos_y_c3_d1) - 18'(r_height_seabed_d1));
            dy_g_sat_c3c = (dy_g18 > 18'sd8191) ? 16'sh1FFF : ((dy_g18 < -18'sd8192) ? -16'sh2000 : 16'(dy_g18));
        end
        begin
            logic signed [15:0] d_ground_raw, wall_cap;
            if (r_wall_h_c3_d3 > 16'sd0) begin
                d_ground_raw = r_dy_g_sat_c3d - (r_dy_g_sat_c3d >>> 3);
            end else if (r_dune_h_d3 > 16'sd16) begin
                d_ground_raw = r_dy_g_sat_c3d <<< 1;
            end else begin
                d_ground_raw = (r_dy_g_sat_c3d <<< 2) - r_dy_g_sat_c3d;
            end
            if (r_wall_h_c3_d3 == 16'sd0 && r_wall_dist_c3_d3 > 16'sd0 && r_pos_y_c3_d2 < 16'sd1088 && d_ground_raw > 16'sd0) begin
                wall_cap = (r_wall_dist_c3_d3 > 16'sd2047) ? 16'sh7FFF : ((r_wall_dist_c3_d3 <<< 1) + r_wall_dist_c3_d3);
                d_ground = (d_ground_raw > wall_cap) ? wall_cap : d_ground_raw;
            end else begin
                d_ground = d_ground_raw;
            end
        end
    end

    //
    // Stage 1 Component Square Registers (Cycle 1)
    //

    logic signed [15:0] carve_off_pipe [0:12];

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

            for (int i = 0; i < 15; i++) begin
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
            for (int i = 1; i < 15; i++) begin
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
            
            // Pipeline underwater_pass through a 12-stage shift register uw_pipe
            underwater_pass_pipe[0] <= underwater_pass;
            for (int i = 1; i < 12; i++) begin
                underwater_pass_pipe[i] <= underwater_pass_pipe[i-1];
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

    logic signed [15:0] g_bias_c3;
    assign g_bias_c3 = oct1 + 16'sh00C0; // +ve = More open, -ve = Thicker

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            g_sum <= 16'sh0000;
            r_g_sum <= 16'sh0000;

            for (int i = 0; i < 10; i++) begin
                g_sum_pipe[i] <= 16'sh0000;
            end
        end else begin
            case (surface_mode)
                2'd1:    g_sum <= (g_bias_c3 >>> 4) + (g_bias_c3 >>> 5);         // Pre-scaled Gyroid
                2'd2:    g_sum <= (oct1 >>> 4) + (oct2 >>> 6) - (radius <<< 2);  // Pre-scaled Rocky FBM with -radius folded
                2'd3:    g_sum <= (r_sin_x_d1 >>> 6) + 16'sh0020;                // Pre-scaled Ribbing with bevel +8 folded
                default: g_sum <= (oct1 >>> 4) + (oct2 >>> 5);
            endcase

            r_g_sum <= g_sum;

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
    // Cycle 14 Combinational Distance Evaluation -> Cycle 15 Output Registers
    //

    logic signed [15:0] dist_sphere;
    logic signed [15:0] dist_carve;
    logic signed [15:0] dist_gyroid;
    logic signed [15:0] d_carve_mod;
    logic signed [15:0] comb_dist_out;
    logic signed [15:0] final_dist_out;
    logic        [3:0]  final_mat_id;
    logic               final_is_ground;
    logic signed [15:0] d_raw;
    logic signed [15:0] d_base;
    logic signed [15:0] g_val;

    always_comb begin: SDF_OUTPUT_EVAL
        logic signed [15:0] t_a_dist, t_b_dist, t_c_dist, t_d_dist;
        logic signed [15:0] t_e_dist, t_f_dist, t_out_dist;
        logic [3:0]         t_a_mat, t_b_mat, t_c_mat, t_d_mat;
        logic [3:0]         t_e_mat, t_f_mat, t_out_mat;
        logic               t_a_gnd, t_b_gnd, t_c_gnd, t_d_gnd;
        logic               t_e_gnd, t_f_gnd, t_out_gnd;

        dist_sphere = sqrt_sq_D - ((surface_mode == 2'b11) ? ((radius + 16'sh0008) <<< 2) : (radius <<< 2));
        dist_carve  = (carve_sqrt_sq_D <<< 1) + (carve_off_pipe[11] <<< 2);
        g_val       = g_sum_pipe[9];

        dist_gyroid = g_val;
        d_raw       = sqrt_sq_D + g_val; // -radius already folded at Cycle 3
        d_carve_mod = dist_carve + g_val; // +16'sh0008 bevel already folded at Cycle 3

        d_base = d_ground_pipe[5];

        if (cur_carve_en) begin
            if (surface_mode == 2'b11) begin // Ribbing + Bevel (folded inside max)
                comb_dist_out = (d_base > -d_carve_mod) ? d_base : -d_carve_mod;
            end else begin
                comb_dist_out = (d_base > -dist_carve) ? d_base : -dist_carve;
            end
        end else begin
            comb_dist_out = d_base;
        end

        t_a_dist = (r_d_pil_carved < r_d_gm) ? r_d_pil_carved : r_d_gm;
        t_a_mat  = (r_d_pil_carved < r_d_gm) ? r_pil_mat_id   : r_mat_gm;
        t_a_gnd  = (r_d_pil_carved < r_d_gm) ? 1'b0           : r_is_g_gm;

        t_b_dist = (d_coral_c12 < d_char_pipe[8]) ? d_coral_c12   : d_char_pipe[8];
        t_b_mat  = (d_coral_c12 < d_char_pipe[8]) ? 4'd7          : char_mat_pipe[8];
        t_b_gnd  = 1'b0;

        t_c_dist = (d_orb_pipe[10] < d_fish_c12) ? d_orb_pipe[10] : d_fish_c12;
        t_c_mat  = (d_orb_pipe[10] < d_fish_c12) ? 4'd9           : 4'd8;
        t_c_gnd  = 1'b0;

        t_d_dist = (d_rel_pipe[11] < d_sh23_pipe[9]) ? d_rel_pipe[11] : d_sh23_pipe[9];
        t_d_mat  = (d_rel_pipe[11] < d_sh23_pipe[9]) ? 4'd9           : (sh23_is_orb_pipe[9] ? 4'd9 : 4'd5);
        t_d_gnd  = 1'b0;

        t_e_dist = (t_b_dist < t_a_dist) ? t_b_dist : t_a_dist;
        t_e_mat  = (t_b_dist < t_a_dist) ? t_b_mat  : t_a_mat;
        t_e_gnd  = (t_b_dist < t_a_dist) ? t_b_gnd  : t_a_gnd;

        t_f_dist = (t_d_dist < t_c_dist) ? t_d_dist : t_c_dist;
        t_f_mat  = (t_d_dist < t_c_dist) ? t_d_mat  : t_c_mat;
        t_f_gnd  = (t_d_dist < t_c_dist) ? t_d_gnd  : t_c_gnd;

        t_out_dist = (t_f_dist < t_e_dist) ? t_f_dist : t_e_dist;
        t_out_mat  = (t_f_dist < t_e_dist) ? t_f_mat  : t_e_mat;
        t_out_gnd  = (t_f_dist < t_e_dist) ? t_f_gnd  : t_e_gnd;

        final_dist_out  = t_out_dist;
        final_mat_id    = t_out_mat;
        final_is_ground = t_out_gnd;
    end

    always_ff @(posedge clk or posedge reset) begin: SDF_OUTPUT_REG
        if (reset) begin
            dist_out       <= 16'sh0000;
            out_valid      <= 1'b0;
            ray_tag_out    <= 4'd0;
            grad_x_out     <= 16'sh0000;
            grad_y_out     <= 16'sh0000;
            grad_z_out     <= 16'sh0000;
            mat_id_out     <= 4'd0;
            wave_blend_out <= 8'd0;
            water_foam_out <= 2'd0;
            is_ground_hit  <= 1'b1;
        end else begin
            dist_out       <= final_dist_out;
            out_valid      <= out_valid_sphere;
            ray_tag_out    <= sqrt_tag_out;
            grad_x_out     <= grad_x_pipe[8];
            grad_y_out     <= grad_y_pipe[8];
            grad_z_out     <= grad_z_pipe[8];
            mat_id_out     <= final_mat_id;
            wave_blend_out <= wave_blend_pipe[11];
            water_foam_out <= final_is_ground ? r_water_foam_gm : 2'd0;
            is_ground_hit  <= final_is_ground;
        end
    end

endmodule
