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
    input  logic signed [15:0] water_radius,
    input  logic signed [15:0] char_x,
    input  logic signed [15:0] char_y,
    input  logic signed [15:0] char_z,
    input  logic        [7:0]  char_yaw,
    input  logic        [7:0]  mon_rise,
    input  logic        [7:0]  mon_wet,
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
    (* max_fanout = 32 *) output logic [3:0] ray_tag_out,
    output logic signed [15:0] pos_x_out, pos_y_out, pos_z_out,
    output logic               is_ground_hit,

    output logic signed [15:0] dist_out,
    output logic signed [15:0] grad_x_out,
    output logic signed [15:0] grad_y_out,
    output logic signed [15:0] grad_z_out,
    output logic        [3:0]  mat_id_out,
    output logic        [7:0]  wave_blend_out,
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
    // Surfer Character SDF Pipeline (Cycle 0 -> Cycle 4 -> 10-stage shift to Cycle 13)
    //
    logic signed [15:0] sin_char_yaw_comb, cos_char_yaw_comb;
    logic signed [15:0] r_sin_char_yaw, r_cos_char_yaw;
    logic signed [15:0] r_ch_dx, r_ch_dy, r_ch_dz;
    logic signed [15:0] r_ch_lx, r_ch_ly, r_ch_lz;
    logic signed [15:0] d_sword_c2, rho_xz_c2, dy_c_c2;
    logic signed [15:0] r_d_sword, r_rho_xz, r_dy_c;
    logic signed [15:0] d_char_c3;
    logic signed [15:0] d_char_pipe [0:9];
    logic        [3:0]  char_mat_pipe [0:9];

    lut_sincos char_sincos_inst (
        .theta  (char_yaw),
        .sin_out(sin_char_yaw_comb),
        .cos_out(cos_char_yaw_comb)
    );

    // Cycle 2: Hover-Sword box + capsule XZ octagonal norm & Y-clamp (registered at Cycle 3)
    always_comb begin : SURFER_SDF_C2
        logic signed [15:0] sb_x, sb_y, sb_z;
        logic signed [15:0] cy_rel, cy_cl, ax_c, az_c;
        logic signed [15:0] m1, m2;

        // Hover-Sword Box: bx = 0.12 (0x001F), by = 0.03 (0x0008), bz = 0.45 (0x0073)
        sb_x = abs(r_ch_lx) - 16'sh001F;
        sb_y = abs(r_ch_ly) - 16'sh0008;
        sb_z = abs(r_ch_lz) - 16'sh0073;
        d_sword_c2 = max3(sb_x, sb_y, sb_z);

        // Cloaked Surfer Capsule: r = 0.12 (0x001F), half-height = 0.175 (0x002D), center y = +0.22 (0x0038)
        cy_rel  = r_ch_ly - 16'sh0038;
        cy_cl   = clamp(cy_rel, -16'sh002D, 16'sh002D);
        dy_c_c2 = abs(cy_rel - cy_cl);
        ax_c    = abs(r_ch_lx);
        az_c    = abs(r_ch_lz);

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

            // Cycle 3: register intermediate sword & capsule norms
            r_d_sword <= d_sword_c2;
            r_rho_xz  <= rho_xz_c2;
            r_dy_c    <= dy_c_c2;

            // Cycle 4 -> Cycle 13: 10-stage shift aligned with d_ground_pipe[9]
            d_char_pipe[0]   <= d_char_c3;
            char_mat_pipe[0] <= 3'd4;
            for (int i = 1; i < 10; i++) begin
                d_char_pipe[i]   <= d_char_pipe[i-1];
                char_mat_pipe[i] <= char_mat_pipe[i-1];
            end
        end
    end

    logic signed [15:0] r_mon_dx, r_mon_dy, r_mon_dz;
    logic signed [15:0] r_mon_lx, r_mon_ly, r_mon_lz;
    logic signed [15:0] d_mon_c2, d_mon_pipe [0:9];
    logic signed [15:0] r_pil_dx, r_pil_dy, r_pil_dz;
    logic signed [15:0] d_pil_c1, d_pil_pipe [0:10];
    logic signed [15:0] r_pc_ax [0:7], r_pc_ay [0:7], r_pc_az [0:7];
    logic signed [15:0] r_pc_d [0:7], r_pc_m4 [0:3], r_pc_m2 [0:1];
    logic signed [15:0] d_pcarve_pipe [0:7];

    always_comb begin
        logic signed [15:0] mbx, mby, mbz, dm_raw, dm_sat;
        mbx = abs(r_mon_lx) - 16'sh0100;
        mby = abs(r_mon_ly) - 16'sh0080;
        mbz = abs(r_mon_lz) - 16'sh0180;
        dm_raw = max3(mbx, mby, mbz);
        dm_sat = (dm_raw > 16'sh1FFF) ? 16'sh1FFF : ((dm_raw < -16'sh2000) ? -16'sh2000 : dm_raw);
        d_mon_c2 = dm_sat <<< 2;
    end

    always_comb begin
        logic signed [15:0] pbx, pby, pbz, dp_raw, dp_sat;
        pbx = abs(r_pil_dx) - 16'sh0180;
        pby = abs(r_pil_dy) - 16'sh0140;
        pbz = abs(r_pil_dz) - 16'sh0080;
        dp_raw = max3(pbx, pby, pbz);
        dp_sat = (dp_raw > 16'sh1FFF) ? 16'sh1FFF : ((dp_raw < -16'sh2000) ? -16'sh2000 : dp_raw);
        d_pil_c1 = dp_sat <<< 2;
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
            for (int i = 0; i < 8; i++) begin
                r_pc_ax[i] <= 16'sh1FFF; r_pc_ay[i] <= 16'sh1FFF; r_pc_az[i] <= 16'sh1FFF;
                r_pc_d[i]  <= 16'sh1FFF;
            end
            for (int i = 0; i < 4; i++) r_pc_m4[i] <= 16'sh1FFF;
            for (int i = 0; i < 2; i++) r_pc_m2[i] <= 16'sh1FFF;
            for (int i = 0; i < 10; i++) d_mon_pipe[i] <= 16'sh7FFF;
            for (int i = 0; i < 11; i++) d_pil_pipe[i] <= 16'sh7FFF;
            for (int i = 0; i < 8; i++)  d_pcarve_pipe[i] <= 16'sh7FFF;
        end else begin
            r_mon_dx <= pos_x_in;
            r_mon_dy <= pos_y_in - (-16'sh0130 + $signed({7'd0, mon_rise, 1'b0}));
            r_mon_dz <= pos_z_in - 16'sh0380;

            r_mon_lx <= r_mon_dx;
            r_mon_ly <= r_mon_dy - 16'((32'(r_mon_dz) * 32'($signed({9'd0, mon_rise[7:1]}))) >>> 8);
            r_mon_lz <= r_mon_dz;

            d_mon_pipe[0] <= d_mon_c2;
            for (int i = 1; i < 10; i++) d_mon_pipe[i] <= d_mon_pipe[i-1];

            r_pil_dx <= pos_x_in;
            r_pil_dy <= pos_y_in - 16'sh0040;
            r_pil_dz <= pos_z_in - 16'sh0680;
            d_pil_pipe[0] <= d_pil_c1;
            for (int i = 1; i < 11; i++) d_pil_pipe[i] <= d_pil_pipe[i-1];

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
    logic        [1:0]  r_sb_shp [0:3];
    logic        [3:0]  r_sb_en;
    logic signed [15:0] sb_d_comb [0:3], r_sb_d [0:3], r_sb_m2 [0:1];
    logic signed [15:0] d_sbin_pipe [0:6];

    always_comb begin
        logic [3:0] bx_s, by_s, bz_s;
        bx_s = pos_x_in[11:8] + 4'd8;
        by_s = pos_y_in[11:8] + 4'd8;
        bz_s = pos_z_in[11:8] + 4'd8;
        bin_bram_addr = {by_s, bz_s, bx_s};
        in_arena_c0 = (pos_x_in >= -16'sh0800 && pos_x_in < 16'sh0800 &&
                       pos_y_in >= -16'sh0800 && pos_y_in < 16'sh0800 &&
                       pos_z_in >= -16'sh0800 && pos_z_in < 16'sh0800);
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
        logic signed [15:0] m1, m2, m3;
        for (int k = 0; k < 4; k++) begin
            if (r_sb_en[k]) begin
                if (r_sb_shp[k] == 2'b01) begin
                    sb_d_comb[k] = max3(r_sb_ax[k] - r_sb_r[k], r_sb_ay[k] - r_sb_r[k], r_sb_az[k] - r_sb_r[k]);
                end else begin
                    m1 = max3(r_sb_ax[k], r_sb_ay[k], r_sb_az[k]);
                    m3 = min3(r_sb_ax[k], r_sb_ay[k], r_sb_az[k]);
                    m2 = r_sb_ax[k] + r_sb_ay[k] + r_sb_az[k] - m1 - m3;
                    sb_d_comb[k] = m1 + (m2 >>> 2) + (m3 >>> 2) - r_sb_r[k];
                end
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
            for (int k = 0; k < 4; k++) begin
                r_sb_ax[k]  <= 16'sh1FFF; r_sb_ay[k] <= 16'sh1FFF; r_sb_az[k] <= 16'sh1FFF;
                r_sb_r[k]   <= 16'sh0000; r_sb_shp[k] <= 2'd0;
                r_sb_d[k]   <= 16'sh1FFF;
            end
            r_sb_m2[0] <= 16'sh1FFF;
            r_sb_m2[1] <= 16'sh1FFF;
            for (int i = 0; i < 7; i++) d_sbin_pipe[i] <= 16'sh7FFF;
        end else begin
            in_arena_c1    <= in_arena_c0;
            r_bin_valid_c2 <= {
                (bin_bram_dout[31:24] != 8'hFF) && in_arena_c1,
                (bin_bram_dout[23:16] != 8'hFF) && in_arena_c1,
                (bin_bram_dout[15:8]  != 8'hFF) && in_arena_c1,
                (bin_bram_dout[7:0]   != 8'hFF) && in_arena_c1
            };
            for (int k = 0; k < 4; k++) begin
                r_sb_en[k]  <= r_bin_valid_c2[k] && prim_rd_data[k][63];
                r_sb_shp[k] <= prim_rd_data[k][61:60];
                r_sb_r[k]   <= $signed({4'd0, prim_rd_data[k][59:48]});
                r_sb_ax[k]  <= abs(pos_x[1] - $signed(prim_rd_data[k][47:32]));
                r_sb_ay[k]  <= abs(pos_y[1] - $signed(prim_rd_data[k][31:16]));
                r_sb_az[k]  <= abs(pos_z[1] - $signed(prim_rd_data[k][15:0]));
                r_sb_d[k]   <= sb_d_comb[k];
            end
            r_sb_m2[0] <= min2(r_sb_d[0], r_sb_d[1]);
            r_sb_m2[1] <= min2(r_sb_d[2], r_sb_d[3]);
            begin
                logic signed [15:0] sb_min, sb_sat;
                sb_min = min2(r_sb_m2[0], r_sb_m2[1]);
                sb_sat = (sb_min > 16'sh1FFF) ? 16'sh1FFF : ((sb_min < -16'sh2000) ? -16'sh2000 : sb_min);
                d_sbin_pipe[0] <= sb_sat <<< 2;
            end
            for (int i = 1; i < 7; i++) d_sbin_pipe[i] <= d_sbin_pipe[i-1];
        end
    end

    logic signed [15:0] r_d_gm, r_d_pil_carved;
    logic        [3:0]  r_mat_gm, r_pil_mat_id;
    logic               r_is_g_gm;
    logic signed [15:0] d_ground_pipe [0:9];
    logic [3:0] mat_id_out_pipe [0:11];
    
    // Coral Pipeline Declarations (0 DSPs, Cycles 1–12)
    logic signed [15:0] flood_margin_c1, cx_c1, cz_c1, cy_c1;
    logic [7:0] cell_hash_c1;
    logic        coral_valid_c1;
    logic signed [15:0] bloom_r_c2, coral_max_c2, coral_mid_c2, coral_min_c2;
    logic        coral_valid_c2;
    logic signed [15:0] d_coral_pipe [0:7];
    logic signed [15:0] d_coral_c12;

    // Leaping Golden Fish SDF Pipeline (0 DSPs, Cycles 1–13)
    logic fish_valid_c1, fish_valid_c2;
    logic signed [15:0] fx_wig_c1, fy_c1, fz_c1;
    logic signed [15:0] fish_max_c2, fish_mid_c2, fish_min_c2;
    logic signed [15:0] d_fish_pipe [0:7];
    logic signed [15:0] d_fish_c12;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_d_gm         <= 16'sh7FFF;
            r_mat_gm       <= 4'd3;
            r_is_g_gm      <= 1'b1;
            r_d_pil_carved <= 16'sh7FFF;
            r_pil_mat_id   <= 4'd5;
            flood_margin_c1 <= 16'sh0000;
            cx_c1 <= 16'sh0000;
            cz_c1 <= 16'sh0000;
            cy_c1 <= 16'sh0000;
            cell_hash_c1 <= 8'd0;
            coral_valid_c1 <= 1'b0;
            bloom_r_c2 <= 16'sh0000;
            coral_max_c2 <= 16'sh0000;
            coral_mid_c2 <= 16'sh0000;
            coral_min_c2 <= 16'sh0000;
            coral_valid_c2 <= 1'b0;
            d_coral_c12 <= 16'sh7FFF;
            for (int i = 0; i < 8; i++) begin
                d_coral_pipe[i] <= 16'sh7FFF;
            end
            
            // Fish pipeline reset
            fish_valid_c1 <= 1'b0;
            fish_valid_c2 <= 1'b0;
            fx_wig_c1 <= 16'sh7FFF;
            fy_c1 <= 16'sh7FFF;
            fz_c1 <= 16'sh7FFF;
            fish_max_c2 <= 16'sh7FFF;
            fish_mid_c2 <= 16'sh7FFF;
            fish_min_c2 <= 16'sh7FFF;
            d_fish_c12 <= 16'sh7FFF;
            for (int i = 0; i < 8; i++) begin
                d_fish_pipe[i] <= 16'sh7FFF;
            end
        end else begin
            logic signed [15:0] diff_gm, h_gm, d_all_c;
            logic signed [15:0] flood_margin_clamped;
            logic signed [15:0] cx_abs, cy_abs, cz_abs;
            logic signed [15:0] r_coral, d_mound, d_mound_sat, d_mound_q6_10, d_cg;
            logic signed [15:0] z_swim, fx, fz, y_arc, wiggle_x;
            logic [7:0]         fish_hash, arc_phase, arc_tri, wig_phase, wig_tri;
            logic signed [15:0] abs_fx, abs_fy, abs_fz, L, az;
            logic signed [15:0] d_fish_raw, d_fish_q6_10;

            diff_gm = abs(d_ground_pipe[8] - d_mon_pipe[9]);
            h_gm    = (diff_gm < 16'sh0100) ? (16'sh0100 - diff_gm) : 16'sh0000;
            r_d_gm  <= min2(d_ground_pipe[8], d_mon_pipe[9]) - (h_gm >>> 2);
            if (diff_gm < $signed({8'd0, mon_wet[7:1], 1'b0}) && mon_wet > 8'd4) begin
                r_mat_gm  <= 4'd2;
                r_is_g_gm <= 1'b0;
            end else if (d_mon_pipe[9] < d_ground_pipe[8]) begin
                r_mat_gm  <= 4'd5;
                r_is_g_gm <= 1'b0;
            end else begin
                r_mat_gm  <= mat_id_out_pipe[10];
                r_is_g_gm <= 1'b1;
            end

            d_all_c        = min2(d_pcarve_pipe[7], d_sbin_pipe[6]);
            r_d_pil_carved <= max2(d_pil_pipe[10], -d_all_c);
            r_pil_mat_id   <= (-d_all_c >= d_pil_pipe[10] - 16'sh0010) ? 4'd6 : 4'd5;

            // Cycle 1 (using water_radius, r_world_radius, pos_x[0], pos_y[0], pos_z[0]):
            flood_margin_c1 <= water_radius - r_world_radius;
            cx_c1 <= {{7{pos_x[0][8]}}, pos_x[0][8:0]};
            cz_c1 <= {{7{pos_z[0][8]}}, pos_z[0][8:0]};
            cell_hash_c1 <= {6'd0, pos_x[0][10:9] ^ pos_z[0][10:9]};
            cy_c1 <= pos_y[0] - (16'shFFA8 + {12'sd0, pos_x[0][10:9] ^ pos_z[0][10:9], 2'd0});
            coral_valid_c1 <= (water_radius > r_world_radius) && ((water_radius - r_world_radius) > 16'sh0080) && (r_world_radius > 16'sh0180);

            // Cycle 2:
            coral_valid_c2 <= coral_valid_c1;
            flood_margin_clamped = (flood_margin_c1 >>> 2);
            if (flood_margin_clamped < 16'sh0000) begin
                bloom_r_c2 <= 16'sh0000;
            end else if (flood_margin_clamped > 16'sh0070) begin
                bloom_r_c2 <= 16'sh0070;
            end else begin
                bloom_r_c2 <= flood_margin_clamped;
            end

            cx_abs = (cx_c1 < 16'sh0000) ? -cx_c1 : cx_c1;
            cy_abs = (cy_c1 < 16'sh0000) ? -cy_c1 : cy_c1;
            cz_abs = (cz_c1 < 16'sh0000) ? -cz_c1 : cz_c1;

            if (cx_abs >= cy_abs && cx_abs >= cz_abs) begin
                coral_max_c2 <= cx_abs;
                if (cy_abs >= cz_abs) begin
                    coral_mid_c2 <= cy_abs;
                    coral_min_c2 <= cz_abs;
                end else begin
                    coral_mid_c2 <= cz_abs;
                    coral_min_c2 <= cy_abs;
                end
            end else if (cy_abs >= cx_abs && cy_abs >= cz_abs) begin
                coral_max_c2 <= cy_abs;
                if (cx_abs >= cz_abs) begin
                    coral_mid_c2 <= cx_abs;
                    coral_min_c2 <= cz_abs;
                end else begin
                    coral_mid_c2 <= cz_abs;
                    coral_min_c2 <= cx_abs;
                end
            end else begin
                coral_max_c2 <= cz_abs;
                if (cx_abs >= cy_abs) begin
                    coral_mid_c2 <= cx_abs;
                    coral_min_c2 <= cy_abs;
                end else begin
                    coral_mid_c2 <= cy_abs;
                    coral_min_c2 <= cx_abs;
                end
            end

            // Cycle 3:
            r_coral = coral_max_c2 + (coral_mid_c2 >>> 1) + (coral_min_c2 >>> 2);
            d_mound = r_coral - bloom_r_c2;

            if (d_mound > 16'sh1FFF) begin
                d_mound_sat = 16'sh1FFF;
            end else if (d_mound < -16'sh2000) begin
                d_mound_sat = -16'sh2000;
            end else begin
                d_mound_sat = d_mound;
            end

            d_mound_q6_10 = d_mound_sat <<< 2;
            d_coral_pipe[0] <= (!coral_valid_c2 || (bloom_r_c2 == 16'sh0000)) ? 16'sh7FFF : d_mound_q6_10;

            // Cycles 4–11:
            for (int i = 1; i < 8; i++) begin
                d_coral_pipe[i] <= d_coral_pipe[i-1];
            end

            // Cycle 12 Gyroid Modulation (registered before Cycle 13 SDF_OUTPUT_EVAL):
            d_cg = d_coral_pipe[7] + (g_sum_pipe[8] >>> 2);
            if (d_coral_pipe[7] < 16'sh7FFF) begin
                d_coral_c12 <= d_cg - (d_cg >>> 2);
            end else begin
                d_coral_c12 <= 16'sh7FFF;
            end

            // Fish pipeline
            fish_valid_c1 <= (water_radius > r_world_radius) && ((water_radius - r_world_radius) > 16'sh0060) && (r_world_radius > 16'sh0100) && (pos_y[0] > 16'sh0066) && (pos_y[0] < 16'sh0233);

            z_swim = pos_z[0] - $signed({6'd0, anim_phase, 2'd0});
            fx = {{7{pos_x[0][8]}}, pos_x[0][8:0]};
            fz = {{7{z_swim[8]}}, z_swim[8:0]};
            fish_hash = {6'd0, pos_x[0][10:9] ^ pos_z[0][10:9]};
            arc_phase = anim_phase + {fish_hash[1:0], 6'd0};

            arc_tri = {1'b0, (arc_phase[7] ? ~arc_phase[6:0] : arc_phase[6:0])};
            y_arc = {10'd0, arc_tri[6:1]};

            fy_c1 <= pos_y[0] - (16'sh0100 + $signed(y_arc));

            wig_phase = fz[7:0] + {anim_phase[5:0], 2'd0};
            wig_tri = {1'b0, (wig_phase[7] ? ~wig_phase[6:0] : wig_phase[6:0])};
            wiggle_x = $signed({9'd0, wig_tri}) - 16'sd64;
            fx_wig_c1 <= fx + (wiggle_x >>> 4);

            fz_c1 <= fz;

            // Cycle 2:
            fish_valid_c2 <= fish_valid_c1;

            L = 16'sh0028;
            abs_fx = abs(fx_wig_c1);
            abs_fy = abs(fy_c1);
            abs_fz = abs(fz_c1);

            az = (abs_fz > L) ? (abs_fz - L) : 16'sh0000;

            if (abs_fx >= abs_fy && abs_fx >= az) begin
                fish_max_c2 <= abs_fx;
                if (abs_fy >= az) begin
                    fish_mid_c2 <= abs_fy;
                    fish_min_c2 <= az;
                end else begin
                    fish_mid_c2 <= az;
                    fish_min_c2 <= abs_fy;
                end
            end else if (abs_fy >= abs_fx && abs_fy >= az) begin
                fish_max_c2 <= abs_fy;
                if (abs_fx >= az) begin
                    fish_mid_c2 <= abs_fx;
                    fish_min_c2 <= az;
                end else begin
                    fish_mid_c2 <= az;
                    fish_min_c2 <= abs_fx;
                end
            end else begin
                fish_max_c2 <= az;
                if (abs_fx >= abs_fy) begin
                    fish_mid_c2 <= abs_fx;
                    fish_min_c2 <= abs_fy;
                end else begin
                    fish_mid_c2 <= abs_fy;
                    fish_min_c2 <= abs_fx;
                end
            end

            // Cycle 3:
            d_fish_raw = (fish_max_c2 + (fish_mid_c2 >>> 1) + (fish_min_c2 >>> 2)) - 16'sh000C;

            if (d_fish_raw > 16'sh1FFF) begin
                d_fish_q6_10 = 16'sh1FFF;
            end else if (d_fish_raw < -16'sh2000) begin
                d_fish_q6_10 = -16'sh2000;
            end else begin
                d_fish_q6_10 = d_fish_raw;
            end

            d_fish_pipe[0] <= fish_valid_c2 ? (d_fish_q6_10 <<< 2) : 16'sh7FFF;

            // Cycles 4–11:
            for (int i = 1; i < 8; i++) begin
                d_fish_pipe[i] <= d_fish_pipe[i-1];
            end

            // Cycle 12:
            if (d_fish_pipe[7] < 16'sh7FFF) begin
                d_fish_c12 <= d_fish_pipe[7] - (d_fish_pipe[7] >>> 2);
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

    // Heightfield for dunes/ocean

    logic [7:0] r_theta1_base, r_theta2_base, r_theta_d2_base, r_theta_rip_base;
    logic [7:0] r_theta1, r_theta2, r_theta_d2, r_theta_rip;
    logic signed [15:0] sin1, cos1, sin2, cos2, sin1_comb, cos1_comb, sin2_comb, cos2_comb;
    logic signed [15:0] sin_d2, cos_d2, sin_d2_comb, cos_d2_comb;
    logic signed [15:0] sin_rip_comb, cos_rip_comb, cos_rip;
    logic signed [15:0] height, wave_h, cos2_s, rip_w;
    logic signed [15:0] ground_y0 = 16'shFF00; // -1.0
    logic signed [15:0] d_ground;
    logic signed [15:0] grad_x, grad_y, grad_z;
    logic signed [15:0] grad_x_pipe [0:9], grad_y_pipe [0:9], grad_z_pipe [0:9];
    logic signed [15:0] world_radius_c0, r_world_radius, depth_c1;
    logic [2:0] mat_id_out_comb;
    logic [7:0] wave_blend_c1;
    logic [7:0] wave_blend_pipe [0:11];

    // Cycle 0: octagonal horizontal radius
    always_comb begin
        world_radius_c0 = max2(abs(pos_x_in), abs(pos_z_in)) + (min2(abs(pos_x_in), abs(pos_z_in)) >>> 1);
    end

    // Cycle 1: material & shore depth ramp (wave_blend = 0 at shore -> 255 at >=1.0 unit deep)
    always_comb begin
        depth_c1 = water_radius - r_world_radius;
        if (depth_c1 <= 16'sh0000) begin
            wave_blend_c1 = 8'd0;
        end else if (depth_c1 >= 16'sh0200) begin
            wave_blend_c1 = 8'd255;
        end else begin
            wave_blend_c1 = depth_c1[8:1];
        end

        if (abs(r_world_radius - water_radius) < 16'sh0008) begin
            mat_id_out_comb = 3'd2; // Thin Foam Edge
        end else if (r_world_radius < water_radius) begin
            mat_id_out_comb = 3'd1; // Water
        end else if (r_world_radius > water_radius) begin
            mat_id_out_comb = 3'd3; // Sand
        end else begin
            mat_id_out_comb = 3'd0; // Default Material (Ground)
        end
    end

    // Cycle 2: LUT lookup from registered r_theta1 (static base) / r_theta2 (animated ocean swell)
    lut_sincos heightfield1 (
        .theta  (r_theta1),
        .sin_out(sin1_comb),
        .cos_out(cos1_comb)
    );

    lut_sincos heightfield2 (
        .theta  (r_theta2),
        .sin_out(sin2_comb),
        .cos_out(cos2_comb)
    );

    // 2nd static crossed dune wave (breaks up 1D sand ridges)
    lut_sincos heightfield_dune2 (
        .theta  (r_theta_d2),
        .sin_out(sin_d2_comb),
        .cos_out(cos_d2_comb)
    );

    // High-frequency normal-only micro-ripple (turbulent water & wind-rippled sand)
    lut_sincos heightfield_ripple (
        .theta  (r_theta_rip),
        .sin_out(sin_rip_comb),
        .cos_out(cos_rip_comb)
    );

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_world_radius <= 16'sh0000;
            r_theta1_base    <= 8'd0;
            r_theta2_base    <= 8'd0;
            r_theta_d2_base  <= 8'd0;
            r_theta_rip_base <= 8'd0;
            r_theta1         <= 8'd0;
            r_theta2         <= 8'd0;
            r_theta_d2       <= 8'd0;
            r_theta_rip      <= 8'd0;
            sin1    <= 16'sh0000;
            cos1    <= 16'sh0100;
            sin2    <= 16'sh0000;
            cos2    <= 16'sh0100;
            sin_d2  <= 16'sh0000;
            cos_d2  <= 16'sh0100;
            cos_rip <= 16'sh0100;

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
            r_theta1_base    <= pos_x_in[10:3] + pos_z_in[11:4];
            r_theta2_base    <= pos_z_in[9:2]  - pos_x_in[10:3];
            r_theta_d2_base  <= pos_z_in[11:4] - pos_x_in[10:3];
            r_theta_rip_base <= pos_x_in[7:0]  + pos_z_in[8:1];

            // Cycle 2 registers
            r_theta1           <= r_theta1_base;
            r_theta2           <= r_theta2_base - anim_phase;
            r_theta_d2         <= r_theta_d2_base;
            r_theta_rip        <= (wave_blend_c1 != 8'd0) ? (r_theta_rip_base + {anim_phase[6:0], 1'b0}) : r_theta_rip_base;
            mat_id_out_pipe[0] <= mat_id_out_comb;
            wave_blend_pipe[0] <= wave_blend_c1;
            for (int i = 1; i < 12; i++) begin
                mat_id_out_pipe[i] <= mat_id_out_pipe[i-1];
                wave_blend_pipe[i] <= wave_blend_pipe[i-1];
            end

            // Cycle 3 registers (aligned with pos_y[2] and wave_blend_pipe[1])
            sin1    <= sin1_comb;
            cos1    <= cos1_comb;
            sin2    <= sin2_comb;
            cos2    <= cos2_comb;
            sin_d2  <= sin_d2_comb;
            cos_d2  <= cos_d2_comb;
            cos_rip <= cos_rip_comb;

            // Cycle 4..13 delay pipes
            grad_x_pipe[0] <= grad_x;
            grad_y_pipe[0] <= grad_y;
            grad_z_pipe[0] <= grad_z;
            d_ground_pipe[0] <= d_ground;

            for (int i = 1; i < 10; i++) begin
                grad_x_pipe[i] <= grad_x_pipe[i-1];
                grad_y_pipe[i] <= grad_y_pipe[i-1];
                grad_z_pipe[i] <= grad_z_pipe[i-1];
                d_ground_pipe[i] <= d_ground_pipe[i-1];
            end
        end
    end

    always_comb begin
        wave_h   = 16'((32'(sin2) * 32'($signed({8'd0, wave_blend_pipe[1]}))) >>> 10);
        cos2_s   = 16'((32'(cos2) * 32'($signed({8'd0, wave_blend_pipe[1]}))) >>> 8);
        rip_w    = (wave_blend_pipe[1] != 8'd0) ? (cos_rip >>> 3) : (cos_rip >>> 5);
        height   = ground_y0 + (sin1 >>> 1) + (sin_d2 >>> 2) + wave_h;
        begin
            logic signed [15:0] dy_g, dy_g_sat;
            dy_g     = pos_y[2] - height;
            dy_g_sat = (dy_g > 16'sh1FFF) ? 16'sh1FFF : ((dy_g < -16'sh2000) ? -16'sh2000 : dy_g);
            d_ground = (dy_g_sat <<< 2) - dy_g_sat;
        end

        grad_x = -((cos1 >>> 1) - (cos_d2 >>> 2) - (cos2_s >>> 2) + rip_w);
        grad_y = 16'sh0100; // Upwards
        grad_z = -((cos1 >>> 2) + (cos_d2 >>> 2) + (cos2_s >>> 1) + rip_w);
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
    logic signed [15:0] final_dist_out;
    logic        [3:0]  final_mat_id;
    logic               final_is_ground;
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

        d_base = d_ground_pipe[9];

        if (cur_carve_en) begin
            if (surface_mode == 2'b11) begin // Ribbing + Bevel (folded inside max)
                comb_dist_out = (d_base > -d_carve_mod) ? d_base : -d_carve_mod;
            end else begin
                comb_dist_out = (d_base > -dist_carve) ? d_base : -dist_carve;
            end
        end else begin
            comb_dist_out = d_base;
        end

        if (r_d_pil_carved < r_d_gm) begin
            final_dist_out  = r_d_pil_carved;
            final_mat_id    = r_pil_mat_id;
            final_is_ground = 1'b0;
        end else begin
            final_dist_out  = r_d_gm;
            final_mat_id    = r_mat_gm;
            final_is_ground = r_is_g_gm;
        end

        if (d_char_pipe[9] < final_dist_out) begin
            final_dist_out  = d_char_pipe[9];
            final_mat_id    = char_mat_pipe[9];
            final_is_ground = 1'b0;
        end

        if (d_coral_c12 < final_dist_out) begin
            final_dist_out  = d_coral_c12;
            final_mat_id    = 4'd7;
            final_is_ground = 1'b0;
        end

        if (d_fish_c12 < final_dist_out) begin
            final_dist_out  = d_fish_c12;
            final_mat_id    = 4'd8;
            final_is_ground = 1'b0;
        end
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
            is_ground_hit  <= 1'b1;
        end else begin
            dist_out       <= final_dist_out;
            out_valid      <= out_valid_sphere;
            ray_tag_out    <= sqrt_tag_out;
            grad_x_out     <= grad_x_pipe[9];
            grad_y_out     <= grad_y_pipe[9];
            grad_z_out     <= grad_z_pipe[9];
            mat_id_out     <= final_mat_id;
            wave_blend_out <= wave_blend_pipe[11];
            is_ground_hit  <= final_is_ground;
        end
    end

endmodule
