`timescale 1ns / 1ps

/*

    Mouse bit/byte mappings:
    mouse_kbd_stick_data:
    [7:0]   = X Displacement
    [15:8]  = Y Displacement
    [16]    = Left Button
    [17]    = Right Button
    [18]    = Middle Button
    [19:25] = Unused
    [24]    = Is Mouse (1 if mouse, 0 if gamepad)
    [25]    = Strobe


    Gamepad bit/byte mappings:
    mouse_kbd_stick_data:
    [7:0]   = Left Stick X
    [15:8]  = Left Stick Y
    [23:16] = Right Stick X
    [31:24] = Right Stick Y

    gamepad_button_data:
    [7:0]   = Left Trigger
    [15:8]  = Right Trigger
    [19:6]  = D-Pad, 8 means empty
    [20]    = Square Button
    [21]    = Cross Button
    [22]    = Circle Button
    [23]    = Triangle Button
    [24]    = Left Shoulder
    [25]    = Right Shoulder
    [26]    = Left Stick Button
    [27]    = Right Stick Button
    [28]    = Share Button
    [29]    = Options Button
    [30]    = Is Gamepad (1 if gamepad, 0 if mouse)
    [31]    = Strobe

*/

module carve_controller(
    input logic clk,
    input logic reset, // Async high reset
    input logic frame_tick,
    input logic [63:0] usb_data_in,

    output logic signed [15:0] carve_x,
    output logic signed [15:0] carve_y,
    output logic signed [15:0] carve_z,
    output logic signed [15:0] origin_x,
    output logic signed [15:0] origin_y,
    output logic signed [15:0] origin_z,
    output logic signed [15:0] char_x,
    output logic signed [15:0] char_y,
    output logic signed [15:0] char_z,
    output logic        [7:0]  char_yaw,
    output logic signed [15:0] char_sin_yaw,
    output logic signed [15:0] char_cos_yaw,
    output logic        [7:0]  char_speed,
    output logic signed [15:0] land_x,
    output logic signed [15:0] land_z,
    output logic signed [15:0] shockwave_r,
    output logic        [7:0]  mon_rise,
    output logic        [7:0]  mon_wet,
    output logic        [7:0]  p_carve_en,
    output logic signed [15:0] p_carve_x [0:7],
    output logic signed [15:0] p_carve_y [0:7],
    output logic signed [15:0] p_carve_z [0:7],
    output logic        [7:0] cam_yaw,
    output logic        [7:0] cam_pitch,
    output logic        [7:0] cam_roll,
    output logic signed [15:0] light_dir_x,
    output logic signed [15:0] light_dir_y,
    output logic signed [15:0] light_dir_z,
    output logic signed [15:0] half_x,
    output logic signed [15:0] half_y,
    output logic signed [15:0] half_z,
    output logic signed [15:0] carve_radius,
    output logic signed [15:0] inv_carve_radius,
    output logic               carve_en,
    output logic        [1:0]  sphere_material,
    output logic        [1:0]  control_mode,
    output logic        [1:0]  surface_mode,
    output logic        [1:0]  tool_shape,
    output logic        [7:0]  anim_phase,
    output logic [1:0] debug_view_mode,
    output logic        boost_fov
);

    logic signed [15:0] step_size = 16'sh0010;

    logic [63:0] usb_data;
    logic [31:0] mouse_kbd_stick_data;
    assign mouse_kbd_stick_data = usb_data[31:0];
    logic [31:0] gamepad_button_data;
    assign gamepad_button_data = usb_data[63:32];

    logic tick_dly;
    logic tick_pulse;
    assign tick_pulse = frame_tick && !tick_dly;

    logic is_mouse;
    logic is_gamepad;
    logic mouse_strobe_dly;
    logic gamepad_strobe_dly;
    logic mouse_packet_pulse;
    logic gamepad_packet_pulse;

    assign is_gamepad = gamepad_button_data[30];
    assign is_mouse = mouse_kbd_stick_data[24];
    assign gamepad_packet_pulse = is_gamepad && (gamepad_button_data[31] != gamepad_strobe_dly);
    assign mouse_packet_pulse = is_mouse && (mouse_kbd_stick_data[25] != mouse_strobe_dly);

    logic [7:0] keycode;
    assign keycode = mouse_kbd_stick_data[7:0];

    logic signed [15:0] delta_x, delta_y;
    logic signed [15:0] delta2_x, delta2_y;

    logic left_btn, right_btn, middle_btn, prev_left_btn;
    assign left_btn   = mouse_kbd_stick_data[16];
    assign right_btn  = mouse_kbd_stick_data[17];
    assign middle_btn = mouse_kbd_stick_data[18];

    logic square_button, cross_button, triangle_button, circle_button, prev_square_button, prev_cross_button, prev_triangle_button;
    assign square_button   = gamepad_button_data[20];
    assign cross_button    = gamepad_button_data[21];
    assign circle_button   = gamepad_button_data[22];
    assign triangle_button = gamepad_button_data[23];

    logic l_shoulder_button, r_shoulder_button, prev_l_shoulder_button, prev_r_shoulder_button;
    assign l_shoulder_button = gamepad_button_data[24];
    assign r_shoulder_button = gamepad_button_data[25];

    logic dpad_up, dpad_down, dpad_left, dpad_right, prev_dpad_up, prev_dpad_down, prev_dpad_left, prev_dpad_right; // dpad_up, dpad_down, dpad_left later
    logic l2_held, r2_held, prev_r2_held;
    logic [2:0] p_carve_wr_ptr;
    logic [9:0] mon_rise_cnt;
    assign mon_rise = mon_rise_cnt[9:2];
    assign l2_held = (gamepad_button_data[7:0] > 8'h20);
    assign r2_held = (gamepad_button_data[15:8] > 8'h20);
    assign dpad_up    = (gamepad_button_data[19:16] == 4'b0000);
    assign dpad_down  = (gamepad_button_data[19:16] == 4'b0100);
    assign dpad_left  = (gamepad_button_data[19:16] == 4'b0110);
    assign dpad_right = (gamepad_button_data[19:16] == 4'b0010);

    logic prev_dpad_down_reg;

    // Signed-magnitude stick calibration
    logic signed [15:0] diff_ls_x, diff_ls_y, diff_rs_x, diff_rs_y;
    logic signed [15:0] mag_ls_x, mag_ls_y, mag_rs_x, mag_rs_y;
    logic signed [15:0] dz_mag_ls_x, dz_mag_ls_y, dz_mag_rs_x, dz_mag_rs_y;
    logic signed [15:0] step_ls_x, step_ls_y, step_rs_x, step_rs_y;
    logic signed [15:0] deadzone_threshold = 16'sh0010;

    // Horizontal Rotation
    logic [7:0] theta_light;
    // Elevation
    logic signed [7:0] phi_light;
    logic signed [15:0] sin_theta_light, cos_theta_light, sin_phi_light, cos_phi_light;
    logic signed [15:0] r_sin_theta_light, r_cos_theta_light, r_sin_phi_light, r_cos_phi_light;
    logic signed [15:0] sin_cam_yaw, cos_cam_yaw, r_sin_cam_yaw, r_cos_cam_yaw;
    logic signed [15:0] sin_char_yaw, cos_char_yaw;
    localparam logic signed [15:0] CHASE_DIST = 16'sh0280; // 2.5 units behind surfer
    logic signed [15:0] r_delta_x, r_delta_y, r_delta2_x, r_delta2_y;
    logic               r_mouse_packet_pulse;

    // Animation
    logic anim_en;
    logic [8:0] anim_cnt;
    assign anim_phase = anim_cnt[8:1];

    // Trochoidal Swell Configuration (Q8.8) — must match sdf_scene.sv
    localparam logic [7:0] TROCH_K_DUNE1  = 8'd24;
    localparam logic [7:0] TROCH_K_DUNE2  = 8'd16;
    localparam logic [7:0] TROCH_K_SWELL1 = 8'd56;
    localparam logic [7:0] TROCH_K_SWELL2 = 8'd40;
    localparam logic signed [15:0] SIM_WATER_RADIUS = 16'sh0380;

    function automatic logic signed [15:0] troch(input logic signed [15:0] s, input logic signed [15:0] c, input logic [7:0] K);
        logic signed [31:0] t;
        t = (((32'(s) * 32'(c)) >>> 13) * 32'($signed(K))) >>> 2;
        troch = 16'(32'(s) + t);
    endfunction

    logic [7:0] theta1, theta_d2, theta2, theta3;
    logic signed [15:0] sin1, cos1, sin_d2, cos_d2, sin2, cos2, sin3, cos3;
    logic signed [15:0] acx_sim, acz_sim, world_r_sim, depth_sim, s1_sim, sd2_sim, s2t_sim, s3t_sim, wave_h_sim, ground_y_sim;
    logic signed [15:0] gx_sim, gz_sim, slope_mag_sim, target_y_sim, drop_lim_sim;
    logic signed [16:0] swell_sum_sim;
    logic [7:0] wave_blend_sim;
    logic wall_ride_next;
    logic signed [31:0] dz_sim, r2_sim, dune_mul_sim, fwd_slope_prod_sim;
    logic signed [15:0] dune_sim, dune_gx_sim, dune_gz_sim, cos2_s_sim, cos3_s_sim, fwd_slope_sim;
    logic [7:0] climb_next;
    logic at_crest_sim, perfect_sim, echo_fire_sim;
    logic signed [15:0] grav_air_sim;

    logic signed [15:0] char_vy_sim;
    logic grounded_sim;
    logic prev_wall_ride;
    logic wall_ride;
    logic [7:0] nitro_meter;
    logic [7:0] climb_ticks, hang_ticks;
    logic [15:0] air_ticks;
    logic perfect_jump, echo_fired, big_jump;
    logic nitro_active;
    assign nitro_active = triangle_button && (nitro_meter != 8'd0);

`ifdef VERILATOR
    always_comb begin
        logic [7:0] xp_s, xt_s;
        logic signed [15:0] wz_s, zw_s, azw_s, u_s, v_s, v2_s, dh_s, xtap_s, gz_s;
        acx_sim = (char_x < 16'sd0) ? (-char_x) : char_x;
        wz_s = char_z - 16'sh1200;
        acz_sim = (wz_s < 16'sd0) ? (-wz_s) : wz_s;
        world_r_sim = (acx_sim > acz_sim) ? (acx_sim + (acz_sim >>> 1)) : (acz_sim + (acx_sim >>> 1));
        depth_sim = SIM_WATER_RADIUS - world_r_sim;
        xp_s = char_x[10:3];
        xt_s = {1'b0, (xp_s[7] ? ~xp_s[6:0] : xp_s[6:0])};
        zw_s = char_z - 16'sd1152 + ($signed({8'd0, xt_s}) - 16'sd64);
        azw_s = (zw_s < 16'sd0) ? -zw_s : zw_s;
        if (zw_s < 16'sd0) u_s = (azw_s >= 16'sd768) ? 16'sd256 : ((azw_s >>> 2) + (azw_s >>> 4) + (azw_s >>> 6));
        else u_s = (azw_s >= 16'sd512) ? 16'sd256 : (azw_s >>> 1);
        if (u_s > 16'sd256) u_s = 16'sd256;
        v_s = 16'sd256 - u_s;
        dz_sim = 32'sd0; r2_sim = 32'sd0; dune_mul_sim = 32'sd0;
        if (v_s > 16'sd0 && acx_sim < 16'sd2560) begin
            v2_s = 16'((32'(v_s) * 32'(v_s)) >>> 8);
            dh_s = (v2_s <<< 1) + v2_s + (v2_s >>> 2);
            dune_sim = dh_s;
            gz_s = (zw_s < 16'sd0) ? (v_s + (v_s >>> 1)) : -(v_s <<< 1);
            dune_gz_sim = gz_s;
            dune_gx_sim = xp_s[7] ? -(dune_gz_sim >>> 3) : (dune_gz_sim >>> 3);
        end else begin
            dune_sim = 16'sd0;
            dune_gx_sim = 16'sd0;
            dune_gz_sim = 16'sd0;
        end
        if (depth_sim <= 16'sd0)
            wave_blend_sim = 8'd0;
        else if (depth_sim >= 16'sh0200)
            wave_blend_sim = 8'd255;
        else
            wave_blend_sim = depth_sim[8:1];
        if (dune_sim > 16'sd0)
            wave_blend_sim = 8'd0;
        theta1 = char_x[10:3] + char_z[11:4];
        theta_d2 = char_z[11:4] - char_x[10:3];
        theta2 = char_z[9:2] - char_x[10:3] - anim_phase;
        theta3 = char_x[9:2] + char_z[10:3] + {anim_phase[6:0], 1'b0};
        s1_sim = troch(sin1, cos1, TROCH_K_DUNE1);
        sd2_sim = troch(sin_d2, cos_d2, TROCH_K_DUNE2);
        s2t_sim = troch(sin2, cos2, TROCH_K_SWELL1);
        s3t_sim = troch(sin3, cos3, TROCH_K_SWELL2);
        swell_sum_sim = s2t_sim + ((s2t_sim > 16'sd0) ? (s2t_sim >>> 2) : 16'sd0) + (s3t_sim >>> 1);
        wave_h_sim = 16'((32'(swell_sum_sim) * 32'($signed({8'd0, wave_blend_sim}))) >>> 10);
        ground_y_sim = 16'(-32'sd256 + 32'(s1_sim >>> 1) + 32'(sd2_sim >>> 2) + 32'(wave_h_sim) + 32'(dune_sim));
        cos2_s_sim = 16'((32'(cos2) * 32'($signed({8'd0, wave_blend_sim}))) >>> 8);
        cos3_s_sim = 16'((32'(cos3) * 32'($signed({8'd0, wave_blend_sim}))) >>> 8);
        gx_sim = (cos1 >>> 2) - (cos_d2 >>> 3) - (cos2_s_sim >>> 2) + (cos3_s_sim >>> 3) + dune_gx_sim;
        gz_sim = (cos1 >>> 3) + (cos_d2 >>> 3) + (cos2_s_sim >>> 1) + (cos3_s_sim >>> 4) + dune_gz_sim;
        slope_mag_sim = ((gx_sim < 16'sd0) ? (-gx_sim) : gx_sim) + ((gz_sim < 16'sd0) ? (-gz_sim) : gz_sim);
        fwd_slope_prod_sim = (32'(gx_sim) * 32'(sin_char_yaw) + 32'(gz_sim) * 32'(cos_char_yaw)) >>> 8;
        fwd_slope_sim = 16'(fwd_slope_prod_sim);
        target_y_sim = ground_y_sim + 16'sd56;
        wall_ride_next = grounded_sim && (slope_mag_sim > 16'sd64) && (char_speed > 8'd32);
        drop_lim_sim = wall_ride_next ? 16'sh00A0 : 16'sh0030;
        climb_next = (fwd_slope_sim > 16'sd8) ? 8'd6 : ((climb_ticks != 8'd0) ? (climb_ticks - 8'd1) : 8'd0);
        at_crest_sim = (fwd_slope_sim <= 16'sd4) && (climb_next != 8'd0);
        perfect_sim = at_crest_sim || wall_ride_next || (l2_held && (mon_rise_cnt > 10'd192));
        echo_fire_sim = perfect_jump && !echo_fired && (char_vy_sim <= 16'sd0);
        grav_air_sim = (echo_fire_sim || (hang_ticks != 8'd0)) ? 16'sd1 :
                       ((big_jump && (char_vy_sim < 16'sd0)) ? 16'sd1 :
                       (big_jump ? 16'sd2 : 16'sd3));
    end
`else
    always_comb begin
        acx_sim = 16'sd0; acz_sim = 16'sd0; world_r_sim = 16'sd0; depth_sim = 16'sd0;
        dz_sim = 32'sd0; r2_sim = 32'sd0; dune_sim = 16'sd0; dune_gx_sim = 16'sd0; dune_gz_sim = 16'sd0; dune_mul_sim = 32'sd0;
        wave_blend_sim = 8'd0; theta1 = 8'd0; theta_d2 = 8'd0; theta2 = 8'd0; theta3 = 8'd0;
        s1_sim = 16'sd0; sd2_sim = 16'sd0; s2t_sim = 16'sd0; s3t_sim = 16'sd0;
        swell_sum_sim = 17'sd0; wave_h_sim = 16'sd0; ground_y_sim = -16'sd256;
        cos2_s_sim = 16'sd0; cos3_s_sim = 16'sd0; gx_sim = 16'sd0; gz_sim = 16'sd0;
        slope_mag_sim = 16'sd0; fwd_slope_prod_sim = 32'sd0; fwd_slope_sim = 16'sd0;
        target_y_sim = -16'sd200;
        wall_ride_next = 1'b0;
        drop_lim_sim = 16'sh0030;
        climb_next = 8'd0;
        at_crest_sim = 1'b0;
        perfect_sim = 1'b0;
        echo_fire_sim = 1'b0;
        grav_air_sim = 16'sd3;
    end
`endif

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_sin_theta_light    <= 16'sh0000;
            r_cos_theta_light    <= 16'sh0100;
            r_sin_phi_light      <= 16'sh0000;
            r_cos_phi_light      <= 16'sh0100;
            r_sin_cam_yaw        <= 16'sh0000;
            r_cos_cam_yaw        <= 16'sh0100;
            char_sin_yaw         <= 16'sh0000;
            char_cos_yaw         <= 16'sh0100;
            r_delta_x            <= 16'sh0000;
            r_delta_y            <= 16'sh0000;
            r_delta2_x           <= 16'sh0000;
            r_delta2_y           <= 16'sh0000;
            r_mouse_packet_pulse <= 1'b0;
            light_dir_x          <= 16'sh0000;
            light_dir_y          <= 16'sh0000;
            light_dir_z          <= 16'sh0000;
            half_x               <= 16'sh0000;
            half_y               <= 16'sh0000;
            half_z               <= 16'sh0000;
        end else begin
            r_sin_theta_light    <= sin_theta_light;
            r_cos_theta_light    <= cos_theta_light;
            r_sin_phi_light      <= sin_phi_light;
            r_cos_phi_light      <= cos_phi_light;
            r_sin_cam_yaw        <= sin_cam_yaw;
            r_cos_cam_yaw        <= cos_cam_yaw;
            char_sin_yaw         <= sin_char_yaw;
            char_cos_yaw         <= cos_char_yaw;
            r_delta_x            <= delta_x;
            r_delta_y            <= delta_y;
            r_delta2_x           <= delta2_x;
            r_delta2_y           <= delta2_y;
            r_mouse_packet_pulse <= mouse_packet_pulse;

            light_dir_x <= 16'((32'(r_cos_phi_light) * 32'(r_sin_theta_light)) >>> 8);
            light_dir_y <= r_sin_phi_light;
            light_dir_z <= -16'((32'(r_cos_phi_light) * 32'(r_cos_theta_light)) >>> 8);

            half_x <= (light_dir_x) >>> 1;
            half_y <= (light_dir_y) >>> 1;
            half_z <= (light_dir_z - 16'sh0100) >>> 1;
        end
    end

    always_comb begin
        delta_x = 16'sh0000;
        delta_y = 16'sh0000;
        delta2_x = 16'sh0000;
        delta2_y = 16'sh0000;

        diff_ls_x = $signed({1'b0, mouse_kbd_stick_data[7:0]}) - 16'sd128;
        diff_ls_y = $signed({1'b0, mouse_kbd_stick_data[15:8]}) - 16'sd128;
        diff_rs_x = $signed({1'b0, mouse_kbd_stick_data[23:16]}) - 16'sd128;
        diff_rs_y = $signed({1'b0, mouse_kbd_stick_data[31:24]}) - 16'sd128;

        mag_ls_x = (diff_ls_x < 16'sd0) ? (-diff_ls_x) : diff_ls_x;
        mag_ls_y = (diff_ls_y < 16'sd0) ? (-diff_ls_y) : diff_ls_y;
        mag_rs_x = (diff_rs_x < 16'sd0) ? (-diff_rs_x) : diff_rs_x;
        mag_rs_y = (diff_rs_y < 16'sd0) ? (-diff_rs_y) : diff_rs_y;

        dz_mag_ls_x = (mag_ls_x > deadzone_threshold) ? (mag_ls_x - deadzone_threshold) : 16'sd0;
        dz_mag_ls_y = (mag_ls_y > deadzone_threshold) ? (mag_ls_y - deadzone_threshold) : 16'sd0;
        dz_mag_rs_x = (mag_rs_x > deadzone_threshold) ? (mag_rs_x - deadzone_threshold) : 16'sd0;
        dz_mag_rs_y = (mag_rs_y > deadzone_threshold) ? (mag_rs_y - deadzone_threshold) : 16'sd0;

        step_ls_x = dz_mag_ls_x >>> 6;
        step_ls_y = dz_mag_ls_y >>> 6;
        step_rs_x = dz_mag_rs_x >>> 6;
        step_rs_y = dz_mag_rs_y >>> 6;

        if (is_gamepad) begin
            delta_x  = (diff_ls_x < 16'sd0) ? (-step_ls_x) : step_ls_x;
            delta_y  = (diff_ls_y < 16'sd0) ? (-step_ls_y) : step_ls_y;
            delta2_x = (diff_rs_x < 16'sd0) ? (-step_rs_x) : step_rs_x;
            delta2_y = (diff_rs_y < 16'sd0) ? (-step_rs_y) : step_rs_y;
        end else if (is_mouse) begin
            delta_x = $signed({ {8{mouse_kbd_stick_data[7]}}, mouse_kbd_stick_data[7:0] });
            delta_y = $signed({ {8{mouse_kbd_stick_data[15]}}, mouse_kbd_stick_data[15:8] });
        end
    end
    

    // 256-entry reciprocal lookup table: 65536 / R (in Q8.8)
    logic signed [15:0] inv_rom [0:255];
    initial begin
        inv_rom[0] = 16'sh7FFF;
        inv_rom[1] = 16'sh7FFF;
        inv_rom[2] = 16'sh7FFF;
        for (int unsigned i = 3; i < 256; i++) begin
            inv_rom[i] = $signed(16'(32'd65536 / i));
        end
    end

    logic signed [15:0] r_move_dx, r_move_dz;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            r_move_dx <= 16'sh0000;
            r_move_dz <= 16'sh0000;
        end else begin
            r_move_dx <= 16'((32'(-r_delta_y) * 32'(r_sin_cam_yaw) + 32'(r_delta_x) * 32'(r_cos_cam_yaw)) >>> 7);
            r_move_dz <= 16'((32'(-r_delta_y) * 32'(r_cos_cam_yaw) - 32'(r_delta_x) * 32'(r_sin_cam_yaw)) >>> 7);
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            carve_x <= 16'sh005A;
            carve_y <= 16'sh005A;
            carve_z <= 16'shFF26;
            carve_radius <= 16'sh005A;
            char_x <= 16'sh0000;
            char_y <= 16'shFF80;
            char_z <= -16'sd384;
            char_yaw <= 8'h00;
            char_speed <= 8'd0;
            char_vy_sim <= 16'sh0000;
            grounded_sim <= 1'b0;
            prev_wall_ride <= 1'b0;
            wall_ride <= 1'b0;
            climb_ticks <= 8'd0;
            hang_ticks <= 8'd0;
            air_ticks <= 16'd0;
            perfect_jump <= 1'b0;
            echo_fired <= 1'b0;
            big_jump <= 1'b0;
            nitro_meter <= 8'd255;
            boost_fov <= 1'b0;
            land_x <= 16'sh0000;
            land_z <= 16'sh0000;
            shockwave_r <= 16'sh0000;
            mon_rise_cnt <= 10'd0;
            mon_wet <= 8'd0;
            p_carve_en <= 8'd0;
            p_carve_wr_ptr <= 3'd0;
            prev_r2_held <= 1'b0;
            for (int i = 0; i < 8; i++) begin
                p_carve_x[i] <= 16'sh0000;
                p_carve_y[i] <= 16'sh0000;
                p_carve_z[i] <= 16'sh0000;
            end
            origin_x <= 16'sh0000;
            origin_y <= 16'sh00C0;
            origin_z <= 16'shFD80;
            cam_yaw <= 8'h00;
            cam_pitch <= 8'd12;
            cam_roll <= 8'h00;
            sphere_material <= 2'b00;
            control_mode <= 2'b10;
            carve_en <= 1'b1;
            prev_left_btn <= 1'b0;
            prev_triangle_button <= 1'b0;
            prev_l_shoulder_button <= 1'b0;
            prev_r_shoulder_button <= 1'b0;
            prev_square_button <= 1'b0;
            prev_cross_button <= 1'b0;
            prev_dpad_up <= 1'b0;
            prev_dpad_down <= 1'b0;
            prev_dpad_left <= 1'b0;
            prev_dpad_right <= 1'b0;
            theta_light <= 8'd32; // ~45 degrees
            phi_light   <= 8'd20; // ~28 degrees elevation
            surface_mode <= 2'b00;
            tool_shape <= 2'b00;
            anim_cnt <= 9'd0;
            anim_en <= 1'b0;
            debug_view_mode <= 2'd0;
            prev_dpad_down_reg <= 1'b0;
        end else if (is_gamepad) begin
            if (tick_pulse) begin
                prev_square_button <= square_button;
                prev_cross_button <= cross_button;
                prev_triangle_button <= triangle_button;
                prev_l_shoulder_button <= l_shoulder_button;
                prev_r_shoulder_button <= r_shoulder_button;
                prev_dpad_up <= dpad_up;
                prev_dpad_down <= dpad_down;
                prev_dpad_left <= dpad_left;
                prev_dpad_right <= dpad_right;
                prev_r2_held <= r2_held;
                
                // Cycle debug view mode on rising edge of dpad_down
                if (dpad_down && !prev_dpad_down_reg) begin
                    case (debug_view_mode)
                        2'd0: debug_view_mode <= 2'd1;
                        2'd1: debug_view_mode <= 2'd2;
                        2'd2: debug_view_mode <= 2'd0;
                        default: debug_view_mode <= 2'd0;
                    endcase
                end
                
                prev_dpad_down_reg <= dpad_down;
                
                if (anim_en) begin
                    anim_cnt <= anim_cnt + 9'd1;
                end
                // Reset Carve Position and Radius
                if (circle_button) begin// Rising Edge
                    carve_x <= 16'sh005A;
                    carve_y <= 16'sh005A;
                    carve_z <= 16'shFF26;
                    carve_radius <= 16'sh005A;
                    char_x <= 16'sh0000;
                    char_y <= 16'shFF80;
                    char_z <= -16'sd384;
                    char_yaw <= 8'h00;
                    char_speed <= 8'd0;
                    char_vy_sim <= 16'sh0000;
                    air_ticks <= 16'd0;
                    land_x <= 16'sh0000;
                    land_z <= 16'sh0000;
                    shockwave_r <= 16'sh0000;
                    mon_rise_cnt <= 10'd0;
            mon_wet <= 8'd0;
                    p_carve_en <= 8'd0;
                    p_carve_wr_ptr <= 3'd0;
                    origin_x <= 16'sh0000;
                    origin_y <= 16'sh00C0;
                    origin_z <= 16'shFD80;
                    cam_yaw <= 8'h00;
                    cam_pitch <= 8'd12;
                    cam_roll <= 8'h00;
                    carve_en <= 1'b1;
                    sphere_material <= 2'b00;
                    control_mode <= 2'b10;
                    theta_light <= 8'd32; // ~45 degrees
                    phi_light   <= 8'd20; // ~28 degrees elevation
                    surface_mode <= 2'b00;
                    tool_shape <= 2'b00;
                end else begin
                    if (square_button && !prev_square_button) // Rising Edge
                        control_mode <= (control_mode >= 2'b10) ? 2'b00 : control_mode + 2'b01;

                    // Change Surface Mode
                    if (dpad_right && !prev_dpad_right) // Rising Edge
                        surface_mode <= surface_mode + 2'b01;
                    if (dpad_left && !prev_dpad_left) // Rising Edge
                        tool_shape <= tool_shape + 2'b01;

                    // Enable/Disable Animation
                    if (dpad_up && !prev_dpad_up) // Rising Edge
                        anim_en <= ~anim_en;

                    if (control_mode == 2'b00) begin
                        if (cross_button && !prev_cross_button) // Rising Edge
                            carve_en <= ~carve_en; // Placeholder

                        if (triangle_button && !prev_triangle_button) // Rising Edge
                            carve_en <= ~carve_en;

                        if ((carve_radius + r_delta2_x) >= 16'sh001A && (carve_radius + r_delta2_x) <= 16'sh00DA) // Bounding for inv
                            carve_radius <= carve_radius + r_delta2_x;

                        if ((carve_x + r_delta_x) >= -16'sh015A && (carve_x + r_delta_x) <= 16'sh015A) // Bounding for x
                            carve_x <= carve_x + r_delta_x;

                        if ((carve_y - r_delta_y) >= -16'sh015A && (carve_y - r_delta_y) <= 16'sh015A) // Bounding for y
                            carve_y <= carve_y - r_delta_y;

                        if ((carve_z - r_delta2_y) >= -16'sh015A && (carve_z - r_delta2_y) <= 16'sh015A) // Bounding for z
                            carve_z <= carve_z - r_delta2_y;
                    end else if (control_mode == 2'b01) begin
                        theta_light <= theta_light + $unsigned(r_delta_x[7:0]);
                        phi_light <= phi_light - $signed(r_delta_y[7:0]);
                    end else if (control_mode == 2'b10) begin
                        char_x <= char_x + r_move_dx;
                        char_z <= char_z + r_move_dz;
                        climb_ticks <= climb_next;
                        if (nitro_active) begin
                            nitro_meter <= (nitro_meter >= 8'd3) ? (nitro_meter - 8'd3) : 8'd0;
                        end else begin
                            nitro_meter <= (nitro_meter <= 8'd254) ? (nitro_meter + 8'd1) : 8'd255;
                        end
                        if (r_delta_x != 16'sh0000 || r_delta_y != 16'sh0000) begin
                            char_yaw <= cam_yaw + $unsigned(r_delta_x[7:0] <<< 2);
                            if (nitro_active)
                                char_speed <= (char_speed >= 8'd207) ? 8'd255 : (char_speed + 8'd48);
                            else
                                char_speed <= (char_speed <= 8'd223) ? (char_speed + 8'd32) : 8'd255;
                        end else begin
                            char_speed <= (char_speed >= 8'd16) ? (char_speed - 8'd16) : 8'd0;
                        end
                        if (l2_held && mon_rise_cnt < 10'd1020) begin
                            mon_rise_cnt <= mon_rise_cnt + 10'd1;
                            mon_wet <= (mon_wet <= 8'd247) ? (mon_wet + 8'd8) : 8'd255;
                        end else if (mon_wet != 8'd0) begin
                            mon_wet <= mon_wet - 8'd1;
                        end
                        if (r2_held && !prev_r2_held) begin
                            p_carve_en[p_carve_wr_ptr] <= 1'b1;
                            p_carve_x[p_carve_wr_ptr]  <= char_x + 16'((32'(16'sh0180) * 32'(char_sin_yaw)) >>> 8);
                            p_carve_y[p_carve_wr_ptr]  <= char_y + 16'sh0040;
                            p_carve_z[p_carve_wr_ptr]  <= char_z + 16'((32'(16'sh0180) * 32'(char_cos_yaw)) >>> 8);
                            p_carve_wr_ptr             <= p_carve_wr_ptr + 3'd1;
                        end
                        // Right Stick: orbit chase camera
                        cam_yaw <= cam_yaw + $unsigned(r_delta2_x[7:0]);
                        cam_pitch <= cam_pitch - $unsigned(r_delta2_y[7:0]);
                        if (grounded_sim) begin
                            if (cross_button && !prev_cross_button) begin
                                grounded_sim <= 1'b0;
                                if (perfect_sim) begin
                                    char_vy_sim <= 16'sh0120;
                                    big_jump <= 1'b1;
                                    perfect_jump <= 1'b1;
                                    echo_fired <= 1'b0;
                                    hang_ticks <= 8'd0;
                                end else if (fwd_slope_sim > 16'sd16 && char_speed >= 8'd224) begin
                                    char_vy_sim <= 16'sh00E0;
                                    big_jump <= 1'b1;
                                    perfect_jump <= 1'b0;
                                end else begin
                                    char_vy_sim <= 16'sh00A0;
                                    big_jump <= 1'b0;
                                    perfect_jump <= 1'b0;
                                end
                                air_ticks <= 16'd0;
                            end else if (prev_wall_ride && !wall_ride_next && char_y > target_y_sim + 16'sh0010) begin
                                grounded_sim <= 1'b0;
                                char_vy_sim <= 16'sh0060 + 16'(char_speed >>> 2);
                                big_jump <= 1'b0;
                                air_ticks <= 16'd0;
                                perfect_jump <= 1'b1;
                                echo_fired <= 1'b0;
                                hang_ticks <= 8'd0;
                            end else if (char_y - target_y_sim > drop_lim_sim) begin
                                grounded_sim <= 1'b0;
                                char_vy_sim <= 16'sh0000;
                                big_jump <= 1'b0;
                                air_ticks <= 16'd0;
                                perfect_jump <= 1'b0;
                                echo_fired <= 1'b0;
                            end else begin
                                char_y <= target_y_sim;
                                char_vy_sim <= 16'sh0000;
                                big_jump <= 1'b0;
                                air_ticks <= 16'd0;
                            end
                        end else begin
                            if (echo_fire_sim) begin
                                echo_fired <= 1'b1;
                                hang_ticks <= 8'd23;
                                land_x <= char_x;
                                land_z <= char_z;
                                shockwave_r <= 16'sh0020;
                            end else if (hang_ticks != 8'd0) begin
                                hang_ticks <= hang_ticks - 8'd1;
                            end
                            char_vy_sim <= char_vy_sim - grav_air_sim;
                            char_y <= char_y + ((char_vy_sim - grav_air_sim) >>> 4);
                            air_ticks <= air_ticks + 16'd1;
                            if ((char_y + ((char_vy_sim - grav_air_sim) >>> 4)) <= target_y_sim) begin
                                char_y <= target_y_sim;
                                grounded_sim <= 1'b1;
                                char_vy_sim <= 16'sh0000;
                                if ((air_ticks + 16'd1) >= 16'd18) begin
                                    land_x <= char_x;
                                    land_z <= char_z;
                                    shockwave_r <= 16'sh0020;
                                end
                                big_jump <= 1'b0;
                                perfect_jump <= 1'b0;
                                echo_fired <= 1'b0;
                                hang_ticks <= 8'd0;
                                air_ticks <= 16'd0;
                            end
                        end
                        wall_ride <= wall_ride_next;
                        prev_wall_ride <= wall_ride;
                    end

                    boost_fov <= (control_mode == 2'b10) && nitro_active;

                    if (shockwave_r != 16'sh0000) begin
                        if (shockwave_r >= 16'sh0280)
                            shockwave_r <= 16'sh0000;
                        else
                            shockwave_r <= shockwave_r + 16'sh0014;
                    end

                    // 3rd-Person Chase Camera tracking surfer
                    origin_x <= char_x - 16'((32'(CHASE_DIST) * 32'(r_sin_cam_yaw)) >>> 8);
                    origin_y <= char_y + 16'sh0140; // +1.25 units above surfer
                    origin_z <= char_z - 16'((32'(CHASE_DIST) * 32'(r_cos_cam_yaw)) >>> 8);

                    // Change Sphere Material
                    if (l_shoulder_button && !prev_l_shoulder_button) // Rising Edge
                        sphere_material <= sphere_material - 2'b01;
                    else if (r_shoulder_button && !prev_r_shoulder_button) // Rising Edge
                        sphere_material <= sphere_material + 2'b01;

                end
            end
        end else if (is_mouse) begin
            if (r_mouse_packet_pulse) begin
                prev_left_btn <= left_btn;

                if (left_btn && !prev_left_btn) // Rising Edge
                    carve_en <= ~carve_en;

                if (right_btn)
                    carve_z <= carve_z + r_delta_y;

                else if (middle_btn) begin
                    if ((carve_radius - r_delta_y) >= 16'sh001A && (carve_radius - r_delta_y) <= 16'sh00DA) // Bounding for inv
                        carve_radius <= carve_radius - r_delta_y;
                end

                else begin
                    carve_x <= carve_x + r_delta_x;
                    carve_y <= carve_y - r_delta_y;
                end
            end
        end else if (tick_pulse) begin
            case (keycode)
                8'h1A: carve_y <= carve_y + step_size; // W
                8'h16: carve_y <= carve_y - step_size; // S
                8'h07: carve_x <= carve_x + step_size; // D
                8'h04: carve_x <= carve_x - step_size; // A
                8'h08: carve_z <= carve_z + step_size; // E
                8'h14: carve_z <= carve_z - step_size; // Q
                8'h15: begin // R (increase radius)
                    if (carve_radius < 16'sh00DA)
                        carve_radius <= carve_radius + step_size;
                end
                8'h09: begin // F (decrease radius)
                    if (carve_radius > 16'sh001A)
                        carve_radius <= carve_radius - step_size;
                end
                8'h2C: carve_en <= ~carve_en; // Space
                default: begin end
            endcase
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            inv_carve_radius <= 16'sh02D8;
            tick_dly <= 1'b0;
            mouse_strobe_dly <= 1'b0;
            gamepad_strobe_dly <= 1'b0;
            usb_data <= 64'b0;
        end else begin
            inv_carve_radius <= inv_rom[carve_radius[7:0]];
            tick_dly <= frame_tick;
            mouse_strobe_dly <= mouse_kbd_stick_data[25];
            gamepad_strobe_dly <= gamepad_button_data[31];
            usb_data <= usb_data_in;
        end
    end

    lut_sincos sincos_inst (
        .theta(theta_light),
        .sin_out(sin_theta_light),
        .cos_out(cos_theta_light)
    );

    lut_sincos sincos_inst2 (
        .theta($unsigned(phi_light)),
        .sin_out(sin_phi_light),
        .cos_out(cos_phi_light)
    );

    lut_sincos sincos_cam_yaw (
        .theta(cam_yaw),
        .sin_out(sin_cam_yaw),
        .cos_out(cos_cam_yaw)
    );

    lut_sincos sincos_char_yaw (
        .theta(char_yaw),
        .sin_out(sin_char_yaw),
        .cos_out(cos_char_yaw)
    );

    lut_sincos sincos_troch1 (
        .theta(theta1),
        .sin_out(sin1),
        .cos_out(cos1)
    );

    lut_sincos sincos_troch2 (
        .theta(theta_d2),
        .sin_out(sin_d2),
        .cos_out(cos_d2)
    );

    lut_sincos sincos_troch3 (
        .theta(theta2),
        .sin_out(sin2),
        .cos_out(cos2)
    );

    lut_sincos sincos_troch4 (
        .theta(theta3),
        .sin_out(sin3),
        .cos_out(cos3)
    );

endmodule
