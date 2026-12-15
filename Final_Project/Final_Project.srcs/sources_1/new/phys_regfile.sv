module phys_regfile (
    input logic clk,
    input logic rst,
    input logic [4:0] phys_ctrl,
    input logic [31:0] phys_data,
    output logic phys_override_en,
    output logic boost_fov,
    output logic signed [15:0] char_x, char_y, char_z,
    output logic [7:0] char_yaw, char_speed,
    output logic signed [15:0] origin_x, origin_y, origin_z,
    output logic [7:0] cam_yaw, cam_pitch, cam_roll,
    output logic [7:0] fov_scale, mon_rise, mon_wet,
    output logic signed [15:0] land_x, land_z,
    output logic [15:0] shockwave_r, water_radius,
    output logic [15:0] flags,
    output logic grounded,
    output logic in_water,
    output logic score_up, score_dn,
    output logic [3:0] gates_cleared,
    output logic [1:0] debug_view_mode,
    output logic [7:0] anim_phase,
    output logic [8:0] wave_phase,
    output logic [2:0] crest_h0, crest_h1, crest_h2,
    output logic [3:0] wave_ext,
    output logic [1:0] wave_ext_id,
    output logic signed [15:0] ramp_x,
    output logic signed [15:0] ramp_z,
    output logic        [7:0]  ramp_h,
    output logic        [2:0]  ramp_dir,
    output logic signed [15:0] arc_x,
    output logic signed [15:0] arc_z,
    output logic        [7:0]  arc_depth,
    output logic        [2:0]  arc_dir,
    output logic        [2:0]  prompt_id,
    output logic        [5:0]  boost_bar,
    output logic        [3:0]  ability_bits,
    output logic        [2:0]  flow_combo,
    output logic        [1:0]  flow_status,
    output logic        [5:0]  flow_bar,
    output logic [7:0] anim_slow,
    output logic signed [7:0] char_pitch,
    output logic signed [7:0] char_roll,
    output logic [1:0] cam_pitch_frac,
    output logic [3:0] cam_roll_frac,
    output logic [3:0] cam_yaw_frac,
    output logic signed [15:0] fish_x,
    output logic signed [15:0] fish_z,
    output logic [7:0] fish_yaw,
    output logic [7:0] orb_r,
    output logic relic_en,
    output logic signed [15:0] relic_x,
    output logic signed [15:0] relic_y,
    output logic signed [15:0] relic_z
);

logic strobe_d1, strobe_d2;
wire strobe = strobe_d1 ^ strobe_d2;

assign boost_fov = flags[1];
assign relic_en = flags[2];
assign orb_r = flags[15:8];
assign grounded = flags[3];
assign in_water = flags[6];
assign score_up = flags[4];
assign score_dn = flags[5];

always_ff @(posedge clk) begin
    if (rst) begin
        strobe_d1 <= 1'b0;
        strobe_d2 <= 1'b0;
    end else begin
        strobe_d1 <= phys_ctrl[4];
        strobe_d2 <= strobe_d1;
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        phys_override_en <= 1'b0;
        char_x <= 16'd0;
        char_y <= 16'd0;
        char_z <= 16'd0;
        char_yaw <= 8'd0;
        char_speed <= 8'd0;
        origin_x <= 16'd0;
        origin_y <= 16'd0;
        origin_z <= 16'd0;
        cam_yaw <= 8'd0;
        cam_pitch <= 8'd0;
        cam_roll <= 8'd0;
        fov_scale <= 8'd128;
        mon_rise <= 8'd0;
        mon_wet <= 8'd0;
        land_x <= 16'd0;
        land_z <= 16'd0;
        shockwave_r <= 16'd0;
        water_radius <= 16'd0;
        flags <= 16'd0;
        gates_cleared <= 4'd0;
        debug_view_mode <= 2'd0;
        anim_phase <= 8'd0;
        wave_phase <= 9'd0;
        crest_h0 <= 3'd0;
        crest_h1 <= 3'd0;
        crest_h2 <= 3'd0;
        wave_ext <= 4'd0;
        wave_ext_id <= 2'd3;
        ramp_x    <= 16'sd0;
        ramp_z    <= 16'sd0;
        ramp_h    <= 8'd0;
        ramp_dir  <= 3'd2;
        arc_x     <= 16'sd0;
        arc_z     <= 16'sd0;
        arc_depth <= 8'd0;
        arc_dir   <= 3'd2;
        prompt_id <= 3'd0;
        boost_bar    <= 6'd63;
        ability_bits <= 4'd0;
        flow_combo   <= 3'd0;
        flow_status  <= 2'd0;
        flow_bar     <= 6'd0;
        anim_slow <= 8'd0;
        char_pitch <= 8'd0;
        char_roll <= 8'd0;
        cam_pitch_frac <= 2'd0;
        cam_roll_frac <= 4'd0;
        cam_yaw_frac <= 4'd0;
        fish_x <= 16'd0;
        fish_z <= 16'd0;
        fish_yaw <= 8'd0;
        relic_x <= 16'sd0;
        relic_y <= 16'sh0166;
        relic_z <= 16'sh0480;
    end else if (strobe) begin
        phys_override_en <= 1'b1;
        case (phys_ctrl[3:0])
            4'd0: begin
                char_x <= phys_data[31:16];
                char_z <= phys_data[15:0];
            end
            4'd1: begin
                char_y <= phys_data[31:16];
                char_yaw <= phys_data[15:8];
                char_speed <= phys_data[7:0];
            end
            4'd2: begin
                origin_x <= phys_data[31:16];
                origin_z <= phys_data[15:0];
            end
            4'd3: begin
                origin_y <= phys_data[31:16];
                cam_yaw <= phys_data[15:8];
                cam_pitch <= phys_data[7:0];
            end
            4'd4: begin
                cam_roll <= phys_data[31:24];
                fov_scale <= phys_data[23:16];
                mon_rise <= phys_data[15:8];
                mon_wet <= phys_data[7:0];
            end
            4'd5: begin
                land_x <= phys_data[31:16];
                land_z <= phys_data[15:0];
            end
            4'd6: begin
                shockwave_r <= phys_data[31:16];
                water_radius <= phys_data[15:0];
            end
            4'd7: begin
                flags <= phys_data[31:16];
                gates_cleared <= phys_data[13:10];
                debug_view_mode <= phys_data[9:8];
                anim_phase <= phys_data[7:0];
            end
            4'd8: begin
                char_roll <= signed'(phys_data[7:0]);
                char_pitch <= signed'(phys_data[15:8]);
                cam_pitch_frac <= phys_data[19:18];
                cam_roll_frac <= phys_data[23:20];
                cam_yaw_frac <= phys_data[27:24];
                fish_yaw <= {phys_data[31:28], 4'd0};
            end
            4'd9: begin
                fish_x <= signed'(phys_data[31:16]);
                fish_z <= signed'(phys_data[15:0]);
            end
            4'd10: begin
                relic_x <= signed'(phys_data[31:16]);
                relic_z <= signed'(phys_data[15:0]);
            end
            4'd11: begin
                relic_y  <= signed'(phys_data[15:0]);
                flow_bar <= phys_data[21:16];
            end
            4'd12: begin
                wave_phase <= phys_data[8:0];
                crest_h0   <= phys_data[11:9];
                crest_h1   <= phys_data[14:12];
                crest_h2   <= phys_data[17:15];
                wave_ext   <= phys_data[21:18];
                wave_ext_id <= phys_data[23:22];
                arc_dir     <= phys_data[26:24];
                flow_combo  <= phys_data[29:27];
                flow_status <= phys_data[31:30];
            end
            4'd13: begin
                ramp_x <= signed'(phys_data[31:16]);
                ramp_z <= signed'(phys_data[15:0]);
            end
            4'd14: begin
                ramp_h    <= phys_data[7:0];
                ramp_dir  <= phys_data[10:8];
                arc_depth <= phys_data[18:11];
                prompt_id <= phys_data[21:19];
                boost_bar    <= phys_data[27:22];
                ability_bits <= phys_data[31:28];
            end
            4'd15: begin
                arc_x <= signed'(phys_data[31:16]);
                arc_z <= signed'(phys_data[15:0]);
            end
        endcase
    end
end

endmodule