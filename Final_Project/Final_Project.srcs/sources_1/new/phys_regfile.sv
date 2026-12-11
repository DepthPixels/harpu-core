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
    output logic [3:0] gates_cleared,
    output logic [1:0] debug_view_mode,
    output logic [7:0] anim_phase,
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
                relic_y <= signed'(phys_data[15:0]);
            end
        endcase
    end
end

endmodule