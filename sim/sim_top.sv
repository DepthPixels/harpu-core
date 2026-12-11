`timescale 1ns / 1ps

module sim_top (
    input  logic        clk,
    input  logic        pixel_clk,
    input  logic        reset,
    input  logic [63:0] usb_data,

    // Color mapper / HUD scanout interface
    input  logic [9:0]  drawX,
    input  logic [9:0]  drawY,
    input  logic [7:0]  fps_in,
    input  logic        hud_en,
    input  logic [15:0] fb_dout_b,

    output logic [16:0] fb_addr,
    output logic [15:0] fb_din,
    output logic        fb_we,
    output logic        frame_done,

    output logic [16:0] cm_addr_b,
    output logic [4:0]  cm_red,
    output logic [5:0]  cm_green,
    output logic [4:0]  cm_blue,

    output logic signed [15:0] carve_x,
    output logic signed [15:0] carve_y,
    output logic signed [15:0] carve_z,
    output logic signed [15:0] carve_radius,
    output logic               carve_en,
    output logic        [1:0]  sphere_material,
    output logic        [1:0]  control_mode,
    output logic        [1:0]  surface_mode,
    output logic        [1:0]  tool_shape,

    output logic signed [15:0] char_x,
    output logic signed [15:0] char_y,
    output logic signed [15:0] char_z,
    output logic signed [15:0] land_x,
    output logic signed [15:0] land_z,
    output logic signed [15:0] shockwave_r
);

    logic signed [15:0] origin_x, origin_y, origin_z;
    logic signed [15:0] char_sin_yaw, char_cos_yaw;
    logic        [7:0]  mon_rise, mon_wet, p_carve_en;
    logic signed [15:0] p_carve_x [0:7], p_carve_y [0:7], p_carve_z [0:7];
    logic        [7:0]  cam_yaw, cam_pitch, cam_roll, char_yaw, char_speed;
    logic signed [15:0] light_dir_x, light_dir_y, light_dir_z;
    logic signed [15:0] half_x, half_y, half_z;
    logic signed [15:0] inv_carve_radius;
    logic        [7:0]  anim_phase;
    logic        [1:0]  debug_view_mode;
    logic               boost_fov;

    carve_controller carve_ctrl_inst (
        .clk(clk),
        .reset(reset),
        .frame_tick(frame_done),
        .usb_data_in(usb_data),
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
        .inv_carve_radius(inv_carve_radius),
        .carve_en(carve_en),
        .sphere_material(sphere_material),
        .control_mode(control_mode),
        .surface_mode(surface_mode),
        .tool_shape(tool_shape),
        .anim_phase(anim_phase),
        .debug_view_mode(debug_view_mode),
        .boost_fov(boost_fov)
    );

    raymarch_core raymarch_inst (
        .clk(clk),
        .reset(reset),
        .carve_en(carve_en),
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
        .bin_bram_addr(),
        .bin_bram_dout(32'hFFFFFFFF),
        .prim_wr_en(1'b0),
        .prim_wr_addr(6'd0),
        .prim_wr_data(64'd0),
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
        .water_radius(16'sh0400),
        .sphere_material(sphere_material),
        .surface_mode(surface_mode),
        .tool_shape(tool_shape),
        .anim_phase(anim_phase),
        .wave_phase(9'd0),
        .crest_h0(3'd0),
        .crest_h1(3'd0),
        .crest_h2(3'd0),
        .debug_view_mode(debug_view_mode),
        .boost_fov(boost_fov),
        .fb_addr(fb_addr),
        .fb_din(fb_din),
        .fb_we(fb_we),
        .frame_done(frame_done)
    );

    logic cm_ena_b;
    color_mapper color_mapper_inst (
        .pixel_clk(pixel_clk),
        .reset(reset),
        .drawX(drawX),
        .drawY(drawY),
        .carve_x(carve_x),
        .carve_y(carve_y),
        .carve_radius(carve_radius),
        .fps_in(fps_in),
        .control_mode(control_mode),
        .tool_id(tool_shape),
        .mode_in(surface_mode),
        .material_in(sphere_material),
        .hud_en(hud_en),
        .address_b(cm_addr_b),
        .ena_b(cm_ena_b),
        .dout_b(fb_dout_b),
        .red(cm_red),
        .green(cm_green),
        .blue(cm_blue)
    );

endmodule
