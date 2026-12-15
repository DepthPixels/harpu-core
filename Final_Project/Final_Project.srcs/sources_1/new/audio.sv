`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: Antonio Chang
// 
// Create Date: 12/07/2026 03:07:38 PM
// Design Name: 
// Module Name: audio
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module audio #(
    parameter logic [13:0] TICK_DIV = 14'd12499
) (
    input  logic clk,
    input  logic reset,
    input  logic carve_en,
    input  logic [1:0] sphere_material,
    input  logic [1:0] control_mode,
    input  logic grounded,
    input  logic in_water,
    input  logic boost_fov,
    input  logic [7:0] char_speed,
    input  logic [7:0] mon_wet,
    input  logic score_up,
    input  logic score_dn,
    output logic pdm_out
    //add more triggers here
);

    //Audio memory locations
    localparam logic [12:0] DIG_START  = 13'd0,    DIG_LEN  = 13'd1200;
    localparam logic [12:0] JUMP_START = 13'd1200, JUMP_LEN = 13'd900;
    localparam logic [12:0] LAND_START = 13'd2100, LAND_LEN = 13'd1300;
    localparam logic [12:0] SCORE_UP_START = 13'd3400, SCORE_UP_LEN = 13'd340;
    localparam logic [12:0] SCORE_DN_START = 13'd3740, SCORE_DN_LEN = 13'd340;
    localparam logic [12:0] W_DIG_START  = 13'd4096, W_DIG_LEN  = 13'd1200;
    localparam logic [12:0] W_JUMP_START = 13'd5296, W_JUMP_LEN = 13'd900;
    localparam logic [12:0] W_LAND_START = 13'd6196, W_LAND_LEN = 13'd1300;

//
logic [13:0] tick_ct;
    logic        tick_8k;

    //tick sampler for 8khz domain
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            tick_ct <= 14'd0;
            tick_8k <= 1'b0;
        end else if (tick_ct == TICK_DIV) begin
            tick_ct <= 14'd0;
            tick_8k <= 1'b1;
        end else begin
            tick_ct <= tick_ct + 14'd1;
            tick_8k <= 1'b0;
        end
    end

    //trigger code
    logic carve_en_d, grounded_d, boost_d;
    logic score_up_d, score_dn_d;
    logic [1:0] mat_d, mode_d;
    logic [7:0] mon_wet_d;


    //trigger for playing audio - add more for surf/jump etc
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            carve_en_d <= 1'b0;
            grounded_d <= 1'b0;
            boost_d    <= 1'b0;
            mat_d      <= 2'b00;
            mode_d     <= 2'b00;
            mon_wet_d  <= 8'd0;
            score_up_d <= 1'b0;
            score_dn_d <= 1'b0;
        end else if (tick_8k) begin
            carve_en_d <= carve_en;
            grounded_d <= grounded;
            boost_d    <= boost_fov;
            mat_d      <= sphere_material;
            mode_d     <= control_mode;
            mon_wet_d  <= mon_wet;
            score_up_d <= score_up;
            score_dn_d <= score_dn;
        end
    end
    
    logic ev_jump, ev_land, ev_boost, ev_carve, ev_mat, ev_mode;
    logic ev_score_up, ev_score_dn, trig;
    
    logic [9:0] air_ticks; //For Jumping vs landing audio

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            air_ticks <= 10'd0;
        end else if (tick_8k) begin
            if (grounded)                   air_ticks <= 10'd0;
            else if (air_ticks != 10'd1023) air_ticks <= air_ticks + 10'd1;
        end
    end
    
    assign ev_jump = grounded_d & ~grounded; //Jumped
    assign ev_land = ~grounded_d & grounded & (air_ticks > 10'd8); //landed
    assign ev_boost = boost_fov & ~boost_d; 
    assign ev_score_up = score_up & ~score_up_d;
    assign ev_score_dn = score_dn & ~score_dn_d;
    
    assign ev_carve = (carve_en & ~carve_en_d) ||
                      ((mon_wet > 8'd8) && (mon_wet_d <= 8'd8));
    assign ev_mat   = (sphere_material != mat_d);
    assign ev_mode  = (control_mode != mode_d);
    
    assign trig = ev_jump | ev_land | ev_score_up | ev_score_dn
                | ev_boost | ev_carve | ev_mat | ev_mode;
    
    logic [12:0] sel_start, sel_len; //Sound clip selector

    always_comb begin
        if (ev_jump)              sel_start = in_water ? W_JUMP_START : JUMP_START;   //assign flags for jump, land etc
        else if (ev_land)         sel_start = in_water ? W_LAND_START : LAND_START;
        else if (ev_score_up)     sel_start = SCORE_UP_START;
        else if (ev_score_dn)     sel_start = SCORE_DN_START;
        else if (ev_boost)        sel_start = in_water ? W_JUMP_START : JUMP_START;
        else                      sel_start = in_water ? W_DIG_START : DIG_START;

        case (sel_start)
            JUMP_START:     sel_len = JUMP_LEN;
            LAND_START:     sel_len = LAND_LEN;
            SCORE_UP_START: sel_len = SCORE_UP_LEN;
            SCORE_DN_START: sel_len = SCORE_DN_LEN;
            W_JUMP_START:   sel_len = W_JUMP_LEN;
            W_LAND_START:   sel_len = W_LAND_LEN;
            W_DIG_START:    sel_len = W_DIG_LEN;
            default:        sel_len = DIG_LEN;
        endcase
    end

    logic [12:0] addr, clip_start, clip_len;
    logic        playing;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            addr       <= 13'd0;
            clip_start <= 13'd0;
            clip_len   <= 13'd1;
            playing    <= 1'b0;
        end else if (tick_8k) begin
            if (trig) begin //Triggered
                addr       <= sel_start;
                clip_start <= sel_start;
                clip_len   <= sel_len;
                playing    <= 1'b1;
            end else if (playing) begin
                if (addr == clip_start + clip_len - 13'd1)
                    playing <= 1'b0; //Finished playing
                else
                    addr <= addr + 13'd1;
            end
        end
    end
    
    logic [7:0] rom [0:8191]; //Audio clip storage
    initial $readmemh("audio.mem", rom);

    logic [7:0] rom_dout;
    always_ff @(posedge clk) rom_dout <= rom[addr];
    
    logic signed [8:0] dac_q;
    always_ff @(posedge clk or posedge reset) begin
        if (reset) dac_q <= 9'sd0;
        else if (tick_8k) dac_q <= playing ? (9'($signed(rom_dout)) <<< 1) : 9'sd0;
    end
    
    logic signed [15:0] sample15;
    logic        [15:0] u;
    logic        [16:0] acc;

    assign sample15 = {{7{dac_q[8]}}, dac_q} <<< 7;      // +-254 -> +-32512
    assign u        = sample15 ^ 16'sh8000;              // 0x8000 = silence

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            acc     <= 17'd0;
            pdm_out <= 1'b0;
        end else begin
            acc     <= {1'b0, acc[15:0]} + {1'b0, u};
            pdm_out <= acc[16];
        end
    end
    
    
endmodule





























