`timescale 1ns / 1ps

module harpu_top (
    input  logic       Clk,
    input  logic       reset_rtl_0,

    // USB signals (MAX3421E host controller)
    input  logic [0:0] gpio_usb_int_tri_i,
    output logic       gpio_usb_rst_tri_o,
    input  logic       usb_spi_miso,
    output logic       usb_spi_mosi,
    output logic       usb_spi_sclk,
    output logic       usb_spi_ss,

    // UART
    input  logic       uart_rtl_0_rxd,
    output logic       uart_rtl_0_txd,

    // HDMI Differential Pairs
    output logic       hdmi_tmds_clk_n,
    output logic       hdmi_tmds_clk_p,
    output logic [2:0] hdmi_tmds_data_n,
    output logic [2:0] hdmi_tmds_data_p,
        
    // Dual 7-Segment HEX Displays
    output logic [7:0] hex_segA,
    output logic [3:0] hex_gridA,
    output logic [7:0] hex_segB,
    output logic [3:0] hex_gridB,
    output logic       left_audio_out,
    output logic       right_audio_out
);
    
    // Internal Clocks & Resets
    logic clk_25MHz, clk_125MHz;
    logic locked;
    logic reset_ah;
    assign reset_ah = reset_rtl_0; // Pushbutton 0 is active-high

    // MicroBlaze USB Keycode Registers
    logic [31:0] keycode0_gpio, keycode1_gpio;

    // Video Scanout & Sync Signals
    logic [9:0] drawX, drawY;
    logic hsync, vsync, vde;
    logic [4:0] red, blue;
    logic [5:0] green;

    // Framebuffer Interconnect (Port A: 100MHz Write, Port B: 25MHz Read)
    logic [16:0] fb_addr_a;
    logic [15:0] fb_din_a;
    logic        fb_ena_a;
    logic        fb_wea_a;

    logic [16:0] fb_addr_b;
    logic        fb_ena_b;
    logic [15:0] fb_dout_b;

    // Carving Control Signals
    logic        carve_en;
    logic signed [15:0] carve_x, carve_y, carve_z;
    logic signed [15:0] carve_radius;
    logic signed [15:0] inv_carve_radius;

    // Phys GPIO signals (placeholder wires)
    logic [4:0] phys_ctrl_gpio;
    logic [31:0] phys_data_gpio;

    logic [7:0] fps_display;
    logic signed [7:0] phys_char_pitch, phys_char_roll;
    logic [1:0] phys_cam_pitch_frac;
    logic [3:0] phys_cam_roll_frac, phys_cam_yaw_frac;

    hex_driver HexA (
        .clk(Clk),
        .reset(reset_ah),
        .in({4'h0, 4'h0, fps_display[7:4], fps_display[3:0]}),
        .hex_seg(hex_segA),
        .hex_grid(hex_gridA)
    );

    logic [1:0] control_mode;
    logic [1:0] debug_view_mode;

    hex_driver HexB (
        .clk(Clk),
        .reset(reset_ah),
        .in({(control_mode == 2'b10) ? 4'hC : (control_mode == 2'b01) ? 4'hB : 4'hA, 4'b0, keycode0_gpio[7:4], keycode0_gpio[3:0]}),
        .hex_seg(hex_segB),
        .hex_grid(hex_gridB)
    );

    // Phys override signals (fish position and orientation)
    logic signed [15:0] phys_fish_x, phys_fish_z;
    logic [7:0] phys_fish_yaw;

    // Muxed fish signals
    logic signed [15:0] mux_fish_x, mux_fish_z;
    logic [7:0] mux_fish_yaw;

    logic [11:0] bin_bram_addr;
    logic [31:0] bin_bram_dout;
    logic [7:0]  prim_wr_ctrl;
    logic [31:0] prim_wr_data_lo, prim_wr_data_hi;
    logic        prim_wr_strobe_dly, prim_wr_en;

    always_ff @(posedge Clk or posedge reset_ah) begin
        if (reset_ah) prim_wr_strobe_dly <= 1'b0;
        else          prim_wr_strobe_dly <= prim_wr_ctrl[6];
    end
    assign prim_wr_en = (prim_wr_ctrl[6] != prim_wr_strobe_dly);

    mb_harpu mb_harpu_i (
        .BRAM_PORTB_0_addr({18'd0, bin_bram_addr, 2'b00}),
        .BRAM_PORTB_0_clk(Clk),
        .BRAM_PORTB_0_din(32'd0),
        .BRAM_PORTB_0_dout(bin_bram_dout),
        .BRAM_PORTB_0_en(1'b1),
        .BRAM_PORTB_0_rst(1'b0),
        .BRAM_PORTB_0_we(4'd0),
        .clk_100MHz(Clk),
        .gpio_usb_int_tri_i(gpio_usb_int_tri_i),
        .gpio_usb_keycode_0_tri_o(keycode0_gpio),
        .gpio_usb_keycode_1_tri_o(keycode1_gpio),
        .gpio_usb_rst_tri_o(gpio_usb_rst_tri_o),
        .phys_ctrl_gpio_tri_o(phys_ctrl_gpio),
        .phys_data_gpio_tri_o(phys_data_gpio),
        .prim_wr_ctrl_tri_o(prim_wr_ctrl),
        .prim_wr_data_hi_tri_o(prim_wr_data_hi),
        .prim_wr_data_lo_tri_o(prim_wr_data_lo),
        .reset_rtl_0(~reset_ah), // MicroBlaze Block Design expects active-low reset
        .uart_rtl_0_rxd(uart_rtl_0_rxd),
        .uart_rtl_0_txd(uart_rtl_0_txd),
        .usb_spi_miso(usb_spi_miso),
        .usb_spi_mosi(usb_spi_mosi),
        .usb_spi_sclk(usb_spi_sclk),
        .usb_spi_ss(usb_spi_ss)
    );
        
    clk_wiz_0 clk_wiz (
        .clk_out1(clk_25MHz),
        .clk_out2(clk_125MHz),
        .reset(reset_ah),
        .locked(locked),
        .clk_in1(Clk)
    );

    vga_controller vga (
        .pixel_clk(clk_25MHz),
        .reset(reset_ah),
        .hs(hsync),
        .vs(vsync),
        .active_nblank(vde),
        .drawX(drawX),
        .drawY(drawY)
    );

    assign fb_ena_a = 1'b1;

    logic [26:0] second_counter;
    always_ff @(posedge Clk or posedge reset_ah) begin
        if (reset_ah) begin
            second_counter <= 27'd0;
        end else if (second_counter == 27'd99999999) begin
            second_counter <= 27'd0;
        end else begin
            second_counter <= second_counter + 27'd1;
        end
    end

    logic [7:0] frame_counter;
    logic       frame_done;
    always_ff @(posedge Clk or posedge reset_ah) begin
        if (reset_ah) begin
            frame_counter <= 8'd0;
        end else if (second_counter == 27'd99999999) begin
            fps_display <= frame_counter;
            frame_counter <= 8'd0;
        end else if (frame_done) begin
            frame_counter <= frame_counter + 8'd1;
        end
    end

    logic [1:0] sphere_material;
    logic [1:0] surface_mode;
    logic [1:0] tool_shape;
    logic [7:0] anim_phase;
    logic [7:0] cam_yaw, cam_pitch, cam_roll;
    logic [7:0] char_yaw;
    logic [7:0] char_speed;
    logic [7:0] mon_rise;
    logic [7:0] mon_wet;
    logic [7:0] p_carve_en;
    logic signed [15:0] p_carve_x [0:7], p_carve_y [0:7], p_carve_z [0:7];
    logic signed [15:0] origin_x, origin_y, origin_z;
    logic signed [15:0] char_x, char_y, char_z;
    logic signed [15:0] char_sin_yaw, char_cos_yaw;
    logic signed [15:0] land_x, land_z, shockwave_r;
    logic signed [15:0] light_dir_x, light_dir_y, light_dir_z;
    logic signed [15:0] half_x, half_y, half_z;

    // Muxed signals
    logic signed [15:0] mux_char_x, mux_char_y, mux_char_z;
    logic [7:0] mux_char_yaw, mux_char_speed;
    logic signed [15:0] mux_char_sin_yaw, mux_char_cos_yaw;
    logic signed [15:0] mux_origin_x, mux_origin_y, mux_origin_z;
    logic [7:0] mux_cam_yaw, mux_cam_pitch, mux_cam_roll;
    logic signed [7:0] mux_char_pitch, mux_char_roll;
    logic [1:0] mux_cam_pitch_frac;
    logic [3:0] mux_cam_roll_frac, mux_cam_yaw_frac;
    logic signed [15:0] mux_land_x, mux_land_z, mux_shockwave_r, mux_water_radius;
    logic [7:0] mux_mon_rise, mux_mon_wet, mux_anim_phase;
    logic [1:0] mux_debug_view_mode;

    logic phys_override_en;
    logic signed [15:0] phys_char_x, phys_char_y, phys_char_z;
    logic [7:0] phys_char_yaw, phys_char_speed;
    logic signed [15:0] phys_origin_x, phys_origin_y, phys_origin_z;
    logic [7:0] phys_cam_yaw, phys_cam_pitch, phys_cam_roll;
    logic signed [15:0] phys_land_x, phys_land_z, phys_shockwave_r, phys_water_radius;
    logic [7:0] phys_mon_rise, phys_mon_wet, phys_anim_phase;
    logic [8:0] phys_wave_phase;
    logic [2:0] phys_crest_h0, phys_crest_h1, phys_crest_h2;
    logic [3:0] phys_wave_ext;
    logic [3:0] mux_wave_ext;
    logic [1:0] phys_wave_ext_id;
    logic [1:0] mux_wave_ext_id;
    logic signed [15:0] phys_ramp_x, phys_ramp_z, mux_ramp_x, mux_ramp_z;
    logic        [7:0]  phys_ramp_h, mux_ramp_h;
    logic        [2:0]  phys_ramp_dir, mux_ramp_dir;
    logic signed [15:0] phys_arc_x, phys_arc_z, mux_arc_x, mux_arc_z;
    logic        [7:0]  phys_arc_depth, mux_arc_depth;
    logic        [2:0]  phys_arc_dir, mux_arc_dir;
    logic        [2:0]  phys_prompt_id, mux_prompt_id;
    logic [5:0] phys_boost_bar, mux_boost_bar;
    logic [3:0] phys_ability_bits, mux_ability_bits;
    logic [2:0] phys_flow_combo, mux_flow_combo;
    logic [1:0] phys_flow_status, mux_flow_status;
    logic [5:0] phys_flow_bar, mux_flow_bar;
    logic [3:0] phys_gates_cleared, mux_gates_cleared;
    logic [1:0] phys_debug_view_mode;
    logic ctrl_boost_fov;
    logic phys_boost_fov;
    logic mux_boost_fov;
    logic phys_grounded;
    logic phys_in_water;
    logic phys_score_up, phys_score_dn;
    logic mux_score_up, mux_score_dn;
    logic mux_grounded;
    logic mux_in_water;
    logic audio_pdm;
    logic [7:0] phys_orb_r, mux_orb_r;
    logic phys_relic_en, mux_relic_en;
    logic signed [15:0] phys_relic_x, phys_relic_y, phys_relic_z;
    logic signed [15:0] mux_relic_x, mux_relic_y, mux_relic_z;

    phys_regfile u_phys_regfile (
        .clk(Clk),
        .rst(reset_ah),
        .phys_ctrl(phys_ctrl_gpio),
        .phys_data(phys_data_gpio),
        .phys_override_en(phys_override_en),
        .char_x(phys_char_x),
        .char_y(phys_char_y),
        .char_z(phys_char_z),
        .char_yaw(phys_char_yaw),
        .char_speed(phys_char_speed),
        .char_pitch(phys_char_pitch),
        .char_roll(phys_char_roll),
        .origin_x(phys_origin_x),
        .origin_y(phys_origin_y),
        .origin_z(phys_origin_z),
        .cam_yaw(phys_cam_yaw),
        .cam_pitch(phys_cam_pitch),
        .cam_roll(phys_cam_roll),
        .cam_pitch_frac(phys_cam_pitch_frac),
        .cam_roll_frac(phys_cam_roll_frac),
        .cam_yaw_frac(phys_cam_yaw_frac),
        .land_x(phys_land_x),
        .land_z(phys_land_z),
        .shockwave_r(phys_shockwave_r),
        .water_radius(phys_water_radius),
        .mon_rise(phys_mon_rise),
        .mon_wet(phys_mon_wet),
        .anim_phase(phys_anim_phase),
        .wave_phase(phys_wave_phase),
        .crest_h0(phys_crest_h0),
        .crest_h1(phys_crest_h1),
        .crest_h2(phys_crest_h2),
        .wave_ext(phys_wave_ext),
        .wave_ext_id(phys_wave_ext_id),
        .ramp_x(phys_ramp_x),
        .ramp_z(phys_ramp_z),
        .ramp_h(phys_ramp_h),
        .ramp_dir(phys_ramp_dir),
        .arc_x(phys_arc_x),
        .arc_z(phys_arc_z),
        .arc_depth(phys_arc_depth),
        .arc_dir(phys_arc_dir),
        .prompt_id(phys_prompt_id),
        .boost_bar(phys_boost_bar),
        .ability_bits(phys_ability_bits),
        .flow_combo(phys_flow_combo),
        .flow_status(phys_flow_status),
        .flow_bar(phys_flow_bar),
        .gates_cleared(phys_gates_cleared),
        .debug_view_mode(phys_debug_view_mode),
        .boost_fov(phys_boost_fov),
        .grounded(phys_grounded),
        .in_water(phys_in_water),
        .score_up(phys_score_up),
        .score_dn(phys_score_dn),
        .fish_x(phys_fish_x),
        .fish_z(phys_fish_z),
        .fish_yaw(phys_fish_yaw),
        .orb_r(phys_orb_r),
        .relic_en(phys_relic_en),
        .relic_x(phys_relic_x),
        .relic_y(phys_relic_y),
        .relic_z(phys_relic_z)
    );

    raymarch_core raymarch_inst (
        .clk(Clk),
        .reset(reset_ah),
        .carve_en(carve_en),
        .carve_x(carve_x),
        .carve_y(carve_y),
        .carve_z(carve_z),
        .origin_x(mux_origin_x),
        .origin_y(mux_origin_y),
        .origin_z(mux_origin_z),
        .char_x(mux_char_x),
        .char_y(mux_char_y),
        .char_z(mux_char_z),
        .char_yaw(mux_char_yaw),
        .char_sin_yaw(mux_char_sin_yaw),
        .char_cos_yaw(mux_char_cos_yaw),
        .char_speed(mux_char_speed),
        .char_pitch(mux_char_pitch),
        .char_roll(mux_char_roll),
        .land_x(mux_land_x),
        .land_z(mux_land_z),
        .shockwave_r(mux_shockwave_r),
        .mon_rise(mux_mon_rise),
        .mon_wet(mux_mon_wet),
        .p_carve_en(p_carve_en),
        .p_carve_x(p_carve_x),
        .p_carve_y(p_carve_y),
        .p_carve_z(p_carve_z),
        .bin_bram_addr(bin_bram_addr),
        .bin_bram_dout(bin_bram_dout),
        .prim_wr_en(prim_wr_en),
        .prim_wr_addr(prim_wr_ctrl[5:0]),
        .prim_wr_data({prim_wr_data_hi, prim_wr_data_lo}),
        .cam_yaw(mux_cam_yaw),
        .cam_pitch(mux_cam_pitch),
        .cam_roll(mux_cam_roll),
        .cam_pitch_frac(mux_cam_pitch_frac),
        .cam_roll_frac(mux_cam_roll_frac),
        .cam_yaw_frac(mux_cam_yaw_frac),
        .light_dir_x(light_dir_x),
        .light_dir_y(light_dir_y),
        .light_dir_z(light_dir_z),
        .half_x(half_x),
        .half_y(half_y),
        .half_z(half_z),
        .carve_radius(carve_radius),
        .fb_addr(fb_addr_a),
        .fb_din(fb_din_a),
        .fb_we(fb_wea_a),
        .frame_done(frame_done),
        .sphere_material(sphere_material),
        .surface_mode(surface_mode),
        .tool_shape(tool_shape),
        .anim_phase(mux_anim_phase),
        .wave_phase(phys_wave_phase),
        .crest_h0(phys_crest_h0),
        .crest_h1(phys_crest_h1),
        .crest_h2(phys_crest_h2),
        .wave_ext(mux_wave_ext),
        .wave_ext_id(mux_wave_ext_id),
        .ramp_x(mux_ramp_x),
        .ramp_z(mux_ramp_z),
        .ramp_h(mux_ramp_h),
        .ramp_dir(mux_ramp_dir),
        .arc_x(mux_arc_x),
        .arc_z(mux_arc_z),
        .arc_depth(mux_arc_depth),
        .arc_dir(mux_arc_dir),
        .debug_view_mode(mux_debug_view_mode),
        .boost_fov(mux_boost_fov),
        .water_radius(mux_water_radius),
        .fish_x(mux_fish_x),
        .fish_z(mux_fish_z),
        .fish_yaw(mux_fish_yaw),
        .orb_r(mux_orb_r),
        .relic_en(mux_relic_en),
        .relic_x(mux_relic_x),
        .relic_y(mux_relic_y),
        .relic_z(mux_relic_z),
        .gates_cleared(mux_gates_cleared)
    );

    carve_controller carve_controller_inst (
        .clk(Clk),
        .reset(reset_ah),
        .frame_tick(frame_done),
        .usb_data_in({ keycode1_gpio, keycode0_gpio }),
        .carve_x(carve_x),
        .carve_y(carve_y),
        .carve_z(carve_z),
        .origin_x(origin_x),
        .origin_y(origin_y),
        .origin_z(origin_z),
        .char_x(char_x),
        .char_y(char_y),
        .char_z(char_z),
        .char_yaw(char_yaw),
        .char_sin_yaw(char_sin_yaw),
        .char_cos_yaw(char_cos_yaw),
        .char_speed(char_speed),
        .land_x(land_x),
        .land_z(land_z),
        .shockwave_r(shockwave_r),
        .mon_rise(mon_rise),
        .mon_wet(mon_wet),
        .p_carve_en(p_carve_en),
        .p_carve_x(p_carve_x),
        .p_carve_y(p_carve_y),
        .p_carve_z(p_carve_z),
        .cam_yaw(cam_yaw),
        .cam_pitch(cam_pitch),
        .cam_roll(cam_roll),
        .light_dir_x(light_dir_x),
        .light_dir_y(light_dir_y),
        .light_dir_z(light_dir_z),
        .half_x(half_x),
        .half_y(half_y),
        .half_z(half_z),
        .carve_radius(carve_radius),
        .carve_en(carve_en),
        .sphere_material(sphere_material),
        .control_mode(control_mode),
        .surface_mode(surface_mode),
        .tool_shape(tool_shape),
        .anim_phase(anim_phase),
        .debug_view_mode(debug_view_mode),
        .boost_fov(ctrl_boost_fov),
        .inv_carve_radius(inv_carve_radius)
    );

    always_ff @(posedge Clk) begin
        mux_char_x <= phys_override_en ? phys_char_x : char_x;
        mux_char_y <= phys_override_en ? phys_char_y : char_y;
        mux_char_z <= phys_override_en ? phys_char_z : char_z;
        mux_char_yaw <= phys_override_en ? phys_char_yaw : char_yaw;
        mux_char_speed <= phys_override_en ? phys_char_speed : char_speed;
        mux_char_pitch <= phys_override_en ? phys_char_pitch : 8'sd0;
        mux_char_roll <= phys_override_en ? phys_char_roll : 8'sd0;
        
        mux_origin_x <= phys_override_en ? phys_origin_x : origin_x;
        mux_origin_y <= phys_override_en ? phys_origin_y : origin_y;
        mux_origin_z <= phys_override_en ? phys_origin_z : origin_z;
        
        mux_cam_yaw <= phys_override_en ? phys_cam_yaw : cam_yaw;
        mux_cam_pitch <= phys_override_en ? phys_cam_pitch : cam_pitch;
        mux_cam_roll <= phys_override_en ? phys_cam_roll : cam_roll;
        mux_cam_pitch_frac <= phys_override_en ? phys_cam_pitch_frac : 2'd0;
        mux_cam_roll_frac <= phys_override_en ? phys_cam_roll_frac : 4'd0;
        mux_cam_yaw_frac <= phys_override_en ? phys_cam_yaw_frac : 4'd0;
        
        mux_land_x <= phys_override_en ? phys_land_x : land_x;
        mux_land_z <= phys_override_en ? phys_land_z : land_z;
        mux_shockwave_r <= phys_override_en ? phys_shockwave_r : shockwave_r;
        mux_water_radius <= phys_override_en ? phys_water_radius : 16'sh0500;
        mux_wave_ext <= phys_override_en ? phys_wave_ext : 4'd0;
        mux_wave_ext_id <= phys_override_en ? phys_wave_ext_id : 2'd3;
        mux_ramp_x    <= phys_override_en ? phys_ramp_x    : 16'sd0;
        mux_ramp_z    <= phys_override_en ? phys_ramp_z    : 16'sd0;
        mux_ramp_h    <= phys_override_en ? phys_ramp_h    : 8'd0;
        mux_ramp_dir  <= phys_override_en ? phys_ramp_dir  : 3'd2;
        mux_arc_x     <= phys_override_en ? phys_arc_x     : 16'sd0;
        mux_arc_z     <= phys_override_en ? phys_arc_z     : 16'sd0;
        mux_arc_depth <= phys_override_en ? phys_arc_depth : 8'd0;
        mux_arc_dir   <= phys_override_en ? phys_arc_dir   : 3'd2;
        mux_prompt_id <= phys_override_en ? phys_prompt_id : 3'd0;
        mux_boost_bar    <= phys_override_en ? phys_boost_bar    : 6'd63;
        mux_ability_bits <= phys_override_en ? phys_ability_bits : 4'd0;
        mux_flow_combo   <= phys_override_en ? phys_flow_combo  : 3'd0;
        mux_flow_status  <= phys_override_en ? phys_flow_status : 2'd0;
        mux_flow_bar     <= phys_override_en ? phys_flow_bar    : 6'd0;
        mux_gates_cleared <= phys_override_en ? phys_gates_cleared : 4'd0;
        mux_orb_r <= phys_override_en ? phys_orb_r : 8'd96;
        mux_relic_en <= phys_override_en ? phys_relic_en : 1'b1;
        mux_relic_x <= phys_override_en ? phys_relic_x : 16'sd0;
        mux_relic_y <= phys_override_en ? phys_relic_y : 16'sh0300;
        mux_relic_z <= phys_override_en ? phys_relic_z : 16'sh1400;
        
        mux_mon_rise <= phys_override_en ? phys_mon_rise : mon_rise;
        mux_mon_wet <= phys_override_en ? phys_mon_wet : mon_wet;
        
        mux_anim_phase <= phys_override_en ? phys_anim_phase : anim_phase;
        mux_debug_view_mode <= phys_override_en ? phys_debug_view_mode : debug_view_mode;
        mux_boost_fov <= phys_override_en ? phys_boost_fov : ctrl_boost_fov;
        mux_grounded <= phys_override_en ? phys_grounded : 1'b0;
        mux_in_water <= phys_override_en ? phys_in_water : 1'b0;
        mux_score_up <= phys_override_en ? phys_score_up : 1'b0;
        mux_score_dn <= phys_override_en ? phys_score_dn : 1'b0;
        
        mux_fish_x <= phys_override_en ? phys_fish_x : 16'sd0;
        mux_fish_z <= phys_override_en ? phys_fish_z : 16'sd0;
        mux_fish_yaw <= phys_override_en ? phys_fish_yaw : 8'd0;
    end

    framebuffer_memory fb_mem_inst (
        .clka(Clk),
        .ena_a(fb_ena_a),
        .wea_a(fb_wea_a),
        .address_a(fb_addr_a),
        .din_a(fb_din_a),
        
        .clkb(clk_25MHz),
        .ena_b(fb_ena_b),
        .address_b(fb_addr_b),
        .dout_b(fb_dout_b)
    );

    color_mapper color_instance (
        .pixel_clk(clk_25MHz),
        .reset(reset_ah),
        .drawX(drawX),
        .drawY(drawY),
        .address_b(fb_addr_b),
        .ena_b(fb_ena_b),
        .dout_b(fb_dout_b),
        .red(red),
        .green(green),
        .blue(blue),
        .carve_x(carve_x),
        .carve_y(carve_y),
        .tool_id(tool_shape),
        .carve_radius(carve_radius),
        .hud_en(1'b1),
        .prompt_id(mux_prompt_id),
        .boost_bar(mux_boost_bar),
        .ability_bits(mux_ability_bits),
        .flow_combo(mux_flow_combo),
        .flow_status(mux_flow_status),
        .flow_bar(mux_flow_bar),
        .fps_in(fps_display),
        .control_mode(control_mode),
        .mode_in(surface_mode),
        .material_in(sphere_material)
    );

    hdmi_tx_0 vga_to_hdmi (
        .pix_clk(clk_25MHz),
        .pix_clkx5(clk_125MHz),
        .pix_clk_locked(locked),
        .rst(reset_ah),
        
        .red(red),
        .green(green),
        .blue(blue),
        .hsync(hsync),
        .vsync(vsync),
        .vde(vde),
        
        .aux0_din(4'b0),
        .aux1_din(4'b0),
        .aux2_din(4'b0),
        .ade(1'b0),
        
        .TMDS_CLK_P(hdmi_tmds_clk_p),          
        .TMDS_CLK_N(hdmi_tmds_clk_n),          
        .TMDS_DATA_P(hdmi_tmds_data_p),         
        .TMDS_DATA_N(hdmi_tmds_data_n)          
    );

    // Instantiate lut_sincos to generate sin/cos values for character yaw
    lut_sincos lut_sincos_inst (
        .theta(mux_char_yaw),
        .sin_out(mux_char_sin_yaw),
        .cos_out(mux_char_cos_yaw)
    );

    audio audio_inst (
        .clk            (Clk),
        .reset          (reset_ah),
        .carve_en       (carve_en),
        .sphere_material(sphere_material),
        .control_mode   (control_mode),
        .grounded       (mux_grounded),
        .in_water       (mux_in_water),
        .boost_fov      (mux_boost_fov),
        .mon_wet        (mux_mon_wet),
        .score_up       (mux_score_up),
        .score_dn       (mux_score_dn),
        .pdm_out        (audio_pdm)
    );

    assign left_audio_out  = audio_pdm;
    assign right_audio_out = audio_pdm;
    
endmodule
