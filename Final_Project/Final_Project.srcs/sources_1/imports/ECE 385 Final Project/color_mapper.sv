`timescale 1ns / 1ps

module color_mapper (
    input  logic        pixel_clk,
    input  logic        reset,
    input  logic [9:0]  drawX,
    input  logic [9:0]  drawY,
    input  logic signed [15:0] carve_x,
    input  logic signed [15:0] carve_y,
    input  logic signed [15:0] carve_radius,
    
    //HUD - FPS, carve size & shape
    
    input logic [7:0] fps_in,
    input logic [1:0] control_mode,
    input logic [1:0] tool_id,mode_in,material_in,
    input logic hud_en,
    input logic [2:0] prompt_id,
    input  logic [5:0] boost_bar,
    input  logic [3:0] ability_bits,
    input  logic [2:0] flow_combo,
    input  logic [1:0] flow_status,
    input  logic [5:0] flow_bar = 6'd0,
    
    // BRAM Port B Read Interface
    output logic [16:0] address_b,
    output logic        ena_b,
    input  logic [15:0] dout_b,

    // RGB Output to hdmi_tx_0 (8-bit per channel TrueColor)
    output logic [4:0]  red,
    output logic [5:0]  green,
    output logic [4:0]  blue
);

    logic [9:0] next_x;
    logic [8:0] tx;
    logic [7:0] ty;
    logic [8:0] lb_rd_addr;
    logic [9:0] next_y;
    logic [8:0] fetch_x;
    logic [7:0] fetch_y;
    logic [15:0] line_buf [0:319];
    logic [15:0] lb_dout;

    // Overlay stuff
    logic signed [15:0] x_0, y_0, R, delta_x, delta_y, x_r_diff, y_r_diff;
    logic signed [15:0] GAP = 16'sd3; // pixel gap
    logic signed [15:0] LENGTH = 16'sd10; // pixel length
    logic signed [15:0] CORNER_LEN = 16'sd4; // pixel corner length

    logic is_crosshair;
    logic is_corner;

    assign x_0 = 320 + (((carve_x <<< 4) - carve_x) >>> 4);
    assign y_0 = 240 - (((carve_y <<< 4) - carve_y) >>> 4);
    assign R = (((carve_radius <<< 4) - carve_radius) >>> 4);

    logic signed [15:0] sx, sy;
    assign sx = $signed({6'd0, drawX});
    assign sy = $signed({6'd0, drawY});

    assign delta_x = (sx > x_0) ? sx - x_0 : x_0 - sx;
    assign delta_y = (sy > y_0) ? sy - y_0 : y_0 - sy;
    assign x_r_diff = (delta_x > R) ? delta_x - R : R - delta_x;
    assign y_r_diff = (delta_y > R) ? delta_y - R : R - delta_y;

    assign is_crosshair = ((delta_x >= GAP) && (delta_x <= LENGTH) && (delta_y <= 16'sd1)) || ((delta_y >= GAP) && (delta_y <= LENGTH) && (delta_x <= 16'sd1));
    assign is_corner = ((x_r_diff <= 16'sd1) && (delta_y >= (R - CORNER_LEN)) && (delta_y <= R)) || ((y_r_diff <= 16'sd1) && (delta_x >= (R - CORNER_LEN)) && (delta_x <= R));
    

    // Compensate for 1-cycle BRAM read latency by pre-fetching next pixel
    assign next_x = (drawX < 10'd639) ? (drawX + 10'd1) : 10'd0;

    // Prefetching stuff
    assign tx = drawX[9:1];
    assign ty = (drawY[0] == 0) ? drawY[8:1] : (drawY[8:1] + 1 > 239) ? 8'd239 : drawY[8:1] + 1;

    // fb_y * 320 + fb_x
    // (fb_y << 8) + (fb_y << 6) + fb_x = 256*y + 64*y + x = 320*y + x
    always_comb begin
        if (drawX == 10'd799) begin
            next_y = (drawY == 10'd524) ? 10'd0 : (drawY + 10'd1);
            fetch_x = 9'd0;
            fetch_y = (next_y[0] == 1'b0) ? next_y[8:1] : ((next_y[8:1] >= 8'd239) ? 8'd239 : (next_y[8:1] + 8'd1));
            lb_rd_addr = 9'd0;
        end else begin
            next_y = drawY;
            fetch_x = (tx >= 9'd319) ? 9'd319 : (tx + 9'd1);
            fetch_y = ty;
        end

        address_b  = ({1'b0, fetch_y, 8'b0} + {3'b0, fetch_y, 6'b0}) + {8'b0, fetch_x};
        lb_rd_addr = fetch_x;
        ena_b      = 1'b1;
    end

    logic [15:0] cur_lb;
    logic [15:0] cur_fb;

    always_ff @(posedge pixel_clk) begin
        if (reset) begin
            cur_fb <= 16'd0;
            cur_lb <= 16'd0;
            lb_dout <= 16'd0;
        end else if (drawX[0] == 1'b0) begin
            cur_fb <= dout_b;
            cur_lb <= lb_dout;
            if (drawY[0] == 1'b0 && drawX < 10'd640 && drawY < 10'd480) begin
                line_buf[tx] <= dout_b;
            end
            lb_dout <= line_buf[lb_rd_addr];
        end else begin
            lb_dout <= line_buf[lb_rd_addr];
        end
    end
    
    //HUD Overlay
    parameter int num_char = 8; //Edit for bigger bounds - set to 8 as initial
    logic [7:0] stab_fps, sync_fps;
    logic [2:0] stab_prompt, sync_prompt;
    logic [5:0] stab_boost, sync_boost;
    logic [3:0] stab_abil, sync_abil;
    logic [2:0] stab_combo, sync_combo;
    logic [1:0] stab_fstat, sync_fstat;
    logic [5:0] stab_fbar, sync_fbar;
    logic[ 1:0] stab_mode, sync_mode;
    logic [1:0] stab_mat, sync_mat;
    always_ff @(posedge pixel_clk) begin
        stab_fps <= fps_in;
        sync_fps <= stab_fps;
        stab_mode <= control_mode;
        sync_mode <= stab_mode;
        stab_mat <= material_in;
        sync_mat <= stab_mat;
        stab_prompt <= prompt_id;
        sync_prompt <= stab_prompt;
        stab_boost <= boost_bar;
        sync_boost <= stab_boost;
        stab_abil <= ability_bits;
        sync_abil <= stab_abil;
        stab_combo <= flow_combo;
        sync_combo <= stab_combo;
        stab_fstat <= flow_status;
        sync_fstat <= stab_fstat;
        stab_fbar  <= flow_bar;
        sync_fbar  <= stab_fbar;
    end
    
    //Conversion for FPS into Decimal
    logic [11:0] holder_dcm;
    logic [3:0] hun,ten,one;
    logic [3:0] bcd_h,bcd_t,bcd_o;
    logic [7:0] post_fps;
    
    hex_to_bcd fps_bcd (.value(sync_fps), .decim(holder_dcm)); //Converts hex to decimal in hundreds, tens, ones
    assign hun = holder_dcm[11:8];
    assign ten = holder_dcm[7:4];
    assign one = holder_dcm[3:0];
    
    always_ff @(posedge pixel_clk) begin //Updates FPS if detects a change(reset, fps dif)
        if (reset) begin
            post_fps <= 8'd0;
            bcd_h <= 4'd0; bcd_t <= 4'd0; bcd_o <= 4'd0;
        end else if (sync_fps != post_fps) begin
            post_fps <= sync_fps;
            bcd_h <= hun; bcd_t <= ten; bcd_o <= one;
        end
    end
    
    logic [6:0] tool_char;
    //Tool Mode Selector - Will be added later
    always_comb begin
        case(sync_mode)
            2'b00:   tool_char = 7'h43;   //C = carve
            2'b01:   tool_char = 7'h4C;   //L = light
            2'b10:   tool_char = 7'h56;   //V = camera view
            default: tool_char = 7'h20; //Else = space
        endcase
    end
    //Codes: F=x46, P=x50, S=x53, C=x43, 
    // A=x41 a=x61, e=x65, r = x72, v=x76
    //abcdefghijklmnopqrstuvwxyz
    //Vals: 0=x30, 9=x39
    //Space: x20
    //FPS hto MODE C 
    logic [6:0] carr [0:num_char-1];
    logic [9:0] char_x0 [0:num_char-1];
    localparam int hud_x = 640 - 8*num_char;
    always_comb begin
        carr[0] = 7'h46; char_x0[0] = hud_x; //FPS hto
        carr[1] = 7'h50; char_x0[1] = hud_x+8;
        carr[2] = 7'h53; char_x0[2] = hud_x+16;
        carr[3] = 7'h20; char_x0[3] = hud_x+24;
        carr[4] = 7'h30 + bcd_h; char_x0[4] = hud_x+32;
        carr[5] = 7'h30 + bcd_t; char_x0[5] = hud_x+40;
        carr[6] = 7'h30 + bcd_o; char_x0[6] = hud_x+48;
        carr[7] = 7'h20; char_x0[7] = hud_x+56; //FIN fps
        /* Update when needed - Only fps is necessary rn.
        carr[8] = 7'h4d; char_x0[8] = hud_x+64; //MAT C
        carr[9] = 7'h41; char_x0[9] = hud_x+72;
        carr[10] = 7'h20; char_x0[10] = hud_x+80;
        carr[11] = 7'h20; char_x0[11] = hud_x+88;
        carr[12] = 7'h20; char_x0[12] = hud_x+96;*/
    end
    
    // Single shared font_rom instance (safe top-left margin to avoid HDMI overscan + dark backdrop)
    localparam logic [9:0] HUD_X0 = 10'd48;
    localparam logic [9:0] HUD_Y0 = 10'd24;
    localparam logic [9:0] HUD_W  = 10'(8 * num_char);
    localparam logic [9:0] HUD_H  = 10'd16;

    logic        hud_inner;
    logic [9:0]  hud_rel_x, hud_rel_y;
    logic [2:0]  hud_char_idx;
    logic [2:0]  hud_col;
    logic [3:0]  hud_row;
    logic [10:0] hud_font_addr;
    logic [7:0]  hud_glyph;
    logic        hud_on;

    assign hud_inner     = (drawX >= HUD_X0) && (drawX < (HUD_X0 + HUD_W)) && (drawY >= HUD_Y0) && (drawY < (HUD_Y0 + HUD_H));
    assign hud_rel_x     = drawX - HUD_X0;
    assign hud_rel_y     = drawY - HUD_Y0;
    assign hud_char_idx  = hud_rel_x[5:3];
    assign hud_col       = hud_rel_x[2:0];
    assign hud_row       = hud_rel_y[3:0];
    localparam logic [9:0] PRM_X0 = 10'd240;
    localparam logic [9:0] PRM_Y0 = 10'd408;
    localparam logic [9:0] PRM_W  = 10'd160;
    localparam logic [9:0] PRM_H  = 10'd16;

    logic        prm_inner, prm_box, prm_on;
    logic [9:0]  prm_rel_x, prm_rel_y;
    logic [4:0]  prm_char_idx;
    logic [6:0]  prm_char;

    assign prm_inner    = (sync_prompt != 3'd0) && (drawX >= PRM_X0) && (drawX < (PRM_X0 + PRM_W)) && (drawY >= PRM_Y0) && (drawY < (PRM_Y0 + PRM_H));
    assign prm_box      = (sync_prompt != 3'd0) && (drawX >= (PRM_X0 - 10'd4)) && (drawX < (PRM_X0 + PRM_W + 10'd4)) && (drawY >= (PRM_Y0 - 10'd4)) && (drawY < (PRM_Y0 + PRM_H + 10'd4));
    assign prm_rel_x    = drawX - PRM_X0;
    assign prm_rel_y    = drawY - PRM_Y0;

    logic        boost_border, boost_inner, boost_fill;
    logic [9:0]  boost_px;
    assign boost_border = (drawX >= 10'd470) && (drawX < 10'd602) && (drawY >= 10'd438) && (drawY < 10'd452);
    assign boost_inner  = (drawX >= 10'd472) && (drawX < 10'd600) && (drawY >= 10'd440) && (drawY < 10'd450);
    assign boost_px     = drawX - 10'd472;
    assign boost_fill   = boost_inner && (boost_px < {3'd0, sync_boost, 1'b0});

    logic        ab_top, ab_left, ab_right, ab_bot, ab_any, ab_active_px;
    logic [9:0]  dx_t, dy_t, dx_l, dy_l, dx_r, dy_r, dx_b, dy_b;
    assign dx_t = (drawX > 10'd536) ? (drawX - 10'd536) : (10'd536 - drawX);
    assign dy_t = (drawY > 10'd394) ? (drawY - 10'd394) : (10'd394 - drawY);
    assign dx_l = (drawX > 10'd516) ? (drawX - 10'd516) : (10'd516 - drawX);
    assign dy_l = (drawY > 10'd410) ? (drawY - 10'd410) : (10'd410 - drawY);
    assign dx_r = (drawX > 10'd556) ? (drawX - 10'd556) : (10'd556 - drawX);
    assign dy_r = (drawY > 10'd410) ? (drawY - 10'd410) : (10'd410 - drawY);
    assign dx_b = (drawX > 10'd536) ? (drawX - 10'd536) : (10'd536 - drawX);
    assign dy_b = (drawY > 10'd426) ? (drawY - 10'd426) : (10'd426 - drawY);

    assign ab_top   = ((dx_t + dy_t) <= 10'd10);
    assign ab_left  = ((dx_l + dy_l) <= 10'd10);
    assign ab_right = ((dx_r + dy_r) <= 10'd10);
    assign ab_bot   = ((dx_b + dy_b) <= 10'd10);
    assign ab_any   = ab_top || ab_left || ab_right || ab_bot;
    assign ab_active_px = (ab_top && sync_abil[1]) || (ab_left && sync_abil[3]) || (ab_right && sync_abil[2]) || (ab_bot && sync_abil[0]);

    logic ab_label_on;
    always_comb begin
        logic [9:0] lx, ly;
        ab_label_on = 1'b0;
        lx = 10'd0;
        ly = 10'd0;
        if (drawX >= 10'd533 && drawX < 10'd540 && drawY >= 10'd392 && drawY < 10'd397) begin
            lx = drawX - 10'd533; ly = drawY - 10'd392;
            case (ly[2:0])
                3'd0: ab_label_on = (lx == 10'd0 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                3'd1: ab_label_on = (lx == 10'd0 || lx == 10'd6);
                3'd2: ab_label_on = (lx == 10'd0 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                3'd3: ab_label_on = (lx == 10'd0 || lx == 10'd4);
                3'd4: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd2 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                default: ab_label_on = 1'b0;
            endcase
        end else if (drawX >= 10'd513 && drawX < 10'd520 && drawY >= 10'd408 && drawY < 10'd413) begin
            lx = drawX - 10'd513; ly = drawY - 10'd408;
            case (ly[2:0])
                3'd0: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd2 || lx == 10'd5);
                3'd1: ab_label_on = (lx == 10'd0 || lx == 10'd2 || lx == 10'd4 || lx == 10'd5);
                3'd2: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd2 || lx == 10'd5);
                3'd3: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd5);
                3'd4: ab_label_on = (lx == 10'd0 || lx == 10'd2 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                default: ab_label_on = 1'b0;
            endcase
        end else if (drawX >= 10'd553 && drawX < 10'd560 && drawY >= 10'd408 && drawY < 10'd413) begin
            lx = drawX - 10'd553; ly = drawY - 10'd408;
            case (ly[2:0])
                3'd0: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd2 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                3'd1: ab_label_on = (lx == 10'd0 || lx == 10'd2 || lx == 10'd6);
                3'd2: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd2 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                3'd3: ab_label_on = (lx == 10'd0 || lx == 10'd1 || lx == 10'd4);
                3'd4: ab_label_on = (lx == 10'd0 || lx == 10'd2 || lx == 10'd4 || lx == 10'd5 || lx == 10'd6);
                default: ab_label_on = 1'b0;
            endcase
        end else if (drawX >= 10'd533 && drawX < 10'd540 && drawY >= 10'd424 && drawY < 10'd429) begin
            lx = drawX - 10'd533; ly = drawY - 10'd424;
            case (ly[2:0])
                3'd0: ab_label_on = (lx == 10'd3);
                3'd1: ab_label_on = (lx == 10'd2 || lx == 10'd4);
                3'd2: ab_label_on = (lx == 10'd1 || lx == 10'd5);
                3'd3: ab_label_on = (lx == 10'd0 || lx == 10'd6);
                3'd4: ab_label_on = (lx <= 10'd6);
                default: ab_label_on = 1'b0;
            endcase
        end
    end
    assign prm_char_idx = prm_rel_x[7:3];

    always_comb begin
        prm_char = 7'h20;
        case (sync_prompt)
            3'd1: case (prm_char_idx)
                5'd0:  prm_char = 7'h48; 5'd1:  prm_char = 7'h4F; 5'd2:  prm_char = 7'h4C; 5'd3:  prm_char = 7'h44;
                5'd5:  prm_char = 7'h4C; 5'd6:  prm_char = 7'h32; 5'd8:  prm_char = 7'h2D;
                5'd10: prm_char = 7'h57; 5'd11: prm_char = 7'h41; 5'd12: prm_char = 7'h56; 5'd13: prm_char = 7'h45;
                5'd15: prm_char = 7'h52; 5'd16: prm_char = 7'h41; 5'd17: prm_char = 7'h4D; 5'd18: prm_char = 7'h50;
                default: prm_char = 7'h20;
            endcase
            3'd2: case (prm_char_idx)
                5'd0:  prm_char = 7'h50; 5'd1:  prm_char = 7'h52; 5'd2:  prm_char = 7'h45; 5'd3:  prm_char = 7'h53; 5'd4: prm_char = 7'h53;
                5'd6:  prm_char = 7'h58; 5'd8:  prm_char = 7'h2D;
                5'd10: prm_char = 7'h43; 5'd11: prm_char = 7'h52; 5'd12: prm_char = 7'h45; 5'd13: prm_char = 7'h53; 5'd14: prm_char = 7'h54;
                5'd16: prm_char = 7'h4A; 5'd17: prm_char = 7'h55; 5'd18: prm_char = 7'h4D; 5'd19: prm_char = 7'h50;
                default: prm_char = 7'h20;
            endcase
            3'd3: case (prm_char_idx)
                5'd0:  prm_char = 7'h48; 5'd1:  prm_char = 7'h4F; 5'd2:  prm_char = 7'h4C; 5'd3:  prm_char = 7'h44;
                5'd5:  prm_char = 7'h52; 5'd6:  prm_char = 7'h32; 5'd8:  prm_char = 7'h2D;
                5'd10: prm_char = 7'h4C; 5'd11: prm_char = 7'h41; 5'd12: prm_char = 7'h4E; 5'd13: prm_char = 7'h44;
                5'd15: prm_char = 7'h41; 5'd16: prm_char = 7'h52; 5'd17: prm_char = 7'h43;
                default: prm_char = 7'h20;
            endcase
            3'd4: case (prm_char_idx)
                5'd0:  prm_char = 7'h48; 5'd1:  prm_char = 7'h4F; 5'd2:  prm_char = 7'h4C; 5'd3:  prm_char = 7'h44;
                5'd5:  prm_char = 7'h52; 5'd6:  prm_char = 7'h31; 5'd8:  prm_char = 7'h2D;
                5'd10: prm_char = 7'h53; 5'd11: prm_char = 7'h55; 5'd12: prm_char = 7'h52; 5'd13: prm_char = 7'h46;
                5'd15: prm_char = 7'h44; 5'd16: prm_char = 7'h52; 5'd17: prm_char = 7'h49; 5'd18: prm_char = 7'h46; 5'd19: prm_char = 7'h54;
                default: prm_char = 7'h20;
            endcase
            default: prm_char = 7'h20;
        endcase
    end
    localparam logic [9:0] CMB_X0 = 10'd484;
    localparam logic [9:0] CMB_Y0 = 10'd136;
    localparam logic [9:0] CMB_W  = 10'd136;
    localparam logic [9:0] CMB_H  = 10'd72;

    logic        cmb_show, cmb_inner, cmb_box, cmb_bar, cmb_text_px, cmb_on, cmb_row0, cmb_row1, cmb_row2, cmb_pbar_bg, cmb_pbar_fill;
    logic [9:0]  cmb_rel_x, cmb_rel_y, cmb_txt_x, cmb_r1_y, cmb_r2_y;
    logic [3:0]  cmb_char_idx, cmb_font_row;
    logic [2:0]  cmb_font_col;
    logic [6:0]  cmb_char;
    logic [15:0] cmb_accent_rgb;

    assign cmb_show     = (sync_combo != 3'd0) || (sync_fstat != 2'd0);
    assign cmb_inner    = cmb_show && (drawX >= CMB_X0) && (drawX < (CMB_X0 + CMB_W)) && (drawY >= CMB_Y0) && (drawY < (CMB_Y0 + CMB_H));
    assign cmb_box      = cmb_show && (drawX >= (CMB_X0 - 10'd3)) && (drawX < (CMB_X0 + CMB_W + 10'd3)) && (drawY >= (CMB_Y0 - 10'd3)) && (drawY < (CMB_Y0 + CMB_H + 10'd3));
    assign cmb_rel_x    = drawX - CMB_X0;
    assign cmb_rel_y    = drawY - CMB_Y0;
    assign cmb_bar      = cmb_inner && (cmb_rel_x < 10'd4);
    assign cmb_txt_x    = cmb_rel_x - 10'd8;
    assign cmb_r1_y     = cmb_rel_y - 10'd36;
    assign cmb_r2_y     = cmb_rel_y - 10'd54;
    assign cmb_row0     = (cmb_rel_y < 10'd32);
    assign cmb_row1     = (cmb_rel_y >= 10'd36) && (cmb_rel_y < 10'd52);
    assign cmb_row2     = (cmb_rel_y >= 10'd54) && (cmb_rel_y < 10'd70);
    assign cmb_pbar_bg  = cmb_inner && cmb_row2 && (sync_fstat == 2'd0) && (cmb_rel_x >= 10'd8) && (cmb_txt_x < 10'd126) && (cmb_r2_y >= 10'd3) && (cmb_r2_y < 10'd11);
    assign cmb_pbar_fill = cmb_pbar_bg && (cmb_txt_x < {3'd0, sync_fbar, 1'b0});
    assign cmb_text_px  = cmb_inner && (cmb_rel_x >= 10'd8) && (cmb_row0 || cmb_row1 || (cmb_row2 && sync_fstat != 2'd0));
    assign cmb_char_idx = cmb_row0 ? {1'b0, cmb_txt_x[6:4]} : cmb_txt_x[6:3];
    assign cmb_font_row = cmb_row0 ? cmb_rel_y[4:1] : (cmb_row1 ? cmb_r1_y[3:0] : cmb_r2_y[3:0]);
    assign cmb_font_col = cmb_row0 ? cmb_txt_x[3:1] : cmb_txt_x[2:0];

    always_comb begin
        if (sync_fstat == 2'd3) begin
            cmb_accent_rgb = 16'hF800;
        end else begin
            case (sync_combo)
                3'd5:    cmb_accent_rgb = 16'hFBE0;
                3'd4:    cmb_accent_rgb = 16'hFC80;
                3'd3:    cmb_accent_rgb = 16'hFFE0;
                3'd2:    cmb_accent_rgb = 16'h47FE;
                3'd1:    cmb_accent_rgb = 16'hA554;
                default: cmb_accent_rgb = 16'hFEA0;
            endcase
        end
    end

    always_comb begin
        cmb_char = 7'h20;
        if (cmb_row0) begin
            if (sync_fstat == 2'd3) begin
                case (cmb_char_idx[2:0])
                    3'd0: cmb_char = 7'h58;
                    3'd2: cmb_char = 7'h57;
                    3'd3: cmb_char = 7'h49;
                    3'd4: cmb_char = 7'h50;
                    3'd5: cmb_char = 7'h45;
                    3'd6: cmb_char = 7'h21;
                    default: cmb_char = 7'h20;
                endcase
            end else begin
                case (sync_combo)
                    3'd1: case (cmb_char_idx[2:0])
                        3'd0: cmb_char = 7'h44; 3'd2: cmb_char = 7'h44; 3'd3: cmb_char = 7'h55; 3'd4: cmb_char = 7'h4C; 3'd5: cmb_char = 7'h4C;
                        default: cmb_char = 7'h20;
                    endcase
                    3'd2: case (cmb_char_idx[2:0])
                        3'd0: cmb_char = 7'h43; 3'd2: cmb_char = 7'h43; 3'd3: cmb_char = 7'h52; 3'd4: cmb_char = 7'h45; 3'd5: cmb_char = 7'h53; 3'd6: cmb_char = 7'h54;
                        default: cmb_char = 7'h20;
                    endcase
                    3'd3: case (cmb_char_idx[2:0])
                        3'd0: cmb_char = 7'h42; 3'd2: cmb_char = 7'h42; 3'd3: cmb_char = 7'h52; 3'd4: cmb_char = 7'h55; 3'd5: cmb_char = 7'h54; 3'd6: cmb_char = 7'h41; 3'd7: cmb_char = 7'h4C;
                        default: cmb_char = 7'h20;
                    endcase
                    3'd4: case (cmb_char_idx[2:0])
                        3'd0: cmb_char = 7'h41; 3'd2: cmb_char = 7'h41; 3'd3: cmb_char = 7'h50; 3'd4: cmb_char = 7'h45; 3'd5: cmb_char = 7'h58;
                        default: cmb_char = 7'h20;
                    endcase
                    3'd5: case (cmb_char_idx[2:0])
                        3'd0: cmb_char = 7'h53; 3'd2: cmb_char = 7'h53; 3'd3: cmb_char = 7'h55; 3'd4: cmb_char = 7'h50; 3'd5: cmb_char = 7'h52; 3'd6: cmb_char = 7'h45; 3'd7: cmb_char = 7'h4D;
                        default: cmb_char = 7'h20;
                    endcase
                    default: case (cmb_char_idx[2:0])
                        3'd2: cmb_char = 7'h53; 3'd3: cmb_char = 7'h54; 3'd4: cmb_char = 7'h59; 3'd5: cmb_char = 7'h4C; 3'd6: cmb_char = 7'h45;
                        default: cmb_char = 7'h20;
                    endcase
                endcase
            end
        end else if (cmb_row1) begin
            case (cmb_char_idx)
                4'd0: cmb_char = 7'h46;
                4'd1: cmb_char = 7'h4C;
                4'd2: cmb_char = 7'h4F;
                4'd3: cmb_char = 7'h57;
                4'd5: cmb_char = 7'h78;
                4'd6: cmb_char = 7'h30 + {4'd0, sync_combo};
                default: cmb_char = 7'h20;
            endcase
        end else if (cmb_row2) begin
            if (sync_fstat == 2'd1) begin
                case (cmb_char_idx)
                    4'd0: cmb_char = 7'h2B; 4'd2: cmb_char = 7'h53; 4'd3: cmb_char = 7'h54; 4'd4: cmb_char = 7'h55; 4'd5: cmb_char = 7'h4E; 4'd6: cmb_char = 7'h54; 4'd7: cmb_char = 7'h21;
                    default: cmb_char = 7'h20;
                endcase
            end else if (sync_fstat == 2'd2) begin
                case (cmb_char_idx)
                    4'd0: cmb_char = 7'h2B; 4'd2: cmb_char = 7'h43; 4'd3: cmb_char = 7'h4C; 4'd4: cmb_char = 7'h45; 4'd5: cmb_char = 7'h41; 4'd6: cmb_char = 7'h4E; 4'd7: cmb_char = 7'h21;
                    default: cmb_char = 7'h20;
                endcase
            end else if (sync_fstat == 2'd3) begin
                case (cmb_char_idx)
                    4'd0: cmb_char = 7'h57; 4'd1: cmb_char = 7'h49; 4'd2: cmb_char = 7'h50; 4'd3: cmb_char = 7'h45; 4'd4: cmb_char = 7'h4F; 4'd5: cmb_char = 7'h55; 4'd6: cmb_char = 7'h54; 4'd7: cmb_char = 7'h21;
                    default: cmb_char = 7'h20;
                endcase
            end else begin
                case (cmb_char_idx)
                    4'd0, 4'd1, 4'd2, 4'd3, 4'd4, 4'd5: cmb_char = 7'h2D;
                    default: cmb_char = 7'h20;
                endcase
            end
        end
    end
    assign hud_font_addr = prm_inner ? {prm_char, prm_rel_y[3:0]} :
                           cmb_inner ? {cmb_char, cmb_font_row} :
                                       {carr[hud_char_idx], hud_row};

    font_rom u_font (
        .addr(hud_font_addr),
        .data(hud_glyph)
    );

    assign hud_on        = hud_inner && hud_glyph[3'd7 - hud_col];
    assign prm_on        = prm_inner && hud_glyph[3'd7 - prm_rel_x[2:0]];
    assign cmb_on        = cmb_text_px && hud_glyph[3'd7 - cmb_font_col];

    logic [4:0] r_fb, r_cur_fb, r_lb, r_cur_lb, r_out;
    logic [5:0] g_fb, g_cur_fb, g_lb, g_cur_lb, g_out;
    logic [4:0] b_fb, b_cur_fb, b_lb, b_cur_lb, b_out;
    logic [15:0] bg_rgb;

    always_comb begin
        r_fb = dout_b[15:11];
        g_fb = dout_b[10:5];
        b_fb = dout_b[4:0];

        r_cur_fb = cur_fb[15:11];
        g_cur_fb = cur_fb[10:5];
        b_cur_fb = cur_fb[4:0];

        r_lb = lb_dout[15:11];
        g_lb = lb_dout[10:5];
        b_lb = lb_dout[4:0];

        r_cur_lb = cur_lb[15:11];
        g_cur_lb = cur_lb[10:5];
        b_cur_lb = cur_lb[4:0];

        // Bilinear Mixing
        case ({drawY[0], drawX[0]})
            2'b00: begin
                r_out = r_fb;
                g_out = g_fb;
                b_out = b_fb;
            end
            2'b01: begin
                r_out = 5'(({1'b0, r_cur_fb} + {1'b0, r_fb}) >> 1);
                g_out = 6'(({1'b0, g_cur_fb} + {1'b0, g_fb}) >> 1);
                b_out = 5'(({1'b0, b_cur_fb} + {1'b0, b_fb}) >> 1);
            end
            2'b10: begin
                r_out = 5'(({1'b0, r_lb} + {1'b0, r_fb}) >> 1);
                g_out = 6'(({1'b0, g_lb} + {1'b0, g_fb}) >> 1);
                b_out = 5'(({1'b0, b_lb} + {1'b0, b_fb}) >> 1);
            end
            2'b11: begin
                r_out = 5'(({2'b0, r_cur_lb} + {2'b0, r_lb} + {2'b0, r_cur_fb} + {2'b0, r_fb} + 7'd2) >> 2);
                g_out = 6'(({2'b0, g_cur_lb} + {2'b0, g_lb} + {2'b0, g_cur_fb} + {2'b0, g_fb} + 8'd2) >> 2);
                b_out = 5'(({2'b0, b_cur_lb} + {2'b0, b_lb} + {2'b0, b_cur_fb} + {2'b0, b_fb} + 7'd2) >> 2);
            end
            default: begin
                r_out = 5'd0;
                g_out = 6'd0;
                b_out = 5'd0;
            end
        endcase

        bg_rgb = {r_out, g_out, b_out};

        if ((drawX < 10'd640) && (drawY < 10'd480)) begin
            if (is_crosshair || is_corner) begin
                {red, green, blue} = ~bg_rgb;
            end else if (hud_on && hud_en) begin
                {red, green, blue} = 16'hFFFF;
            end else if (hud_inner && hud_en) begin
                {red, green, blue} = 16'h10C4;
            end else if (prm_on && hud_en) begin
                {red, green, blue} = 16'hFFFF;
            end else if (prm_inner && hud_en) begin
                {red, green, blue} = 16'h10C4;
            end else if (prm_box && hud_en) begin
                {red, green, blue} = 16'hFEA0;
            end else if (cmb_bar && hud_en) begin
                {red, green, blue} = cmb_accent_rgb;
            end else if (cmb_pbar_fill && hud_en) begin
                {red, green, blue} = cmb_accent_rgb;
            end else if (cmb_pbar_bg && hud_en) begin
                {red, green, blue} = 16'h2104;
            end else if (cmb_on && hud_en) begin
                {red, green, blue} = cmb_row0 ? cmb_accent_rgb : ((sync_fstat == 2'd3) ? 16'hF800 : 16'hFFFF);
            end else if (cmb_inner && hud_en) begin
                {red, green, blue} = 16'h0842;
            end else if (cmb_box && hud_en) begin
                {red, green, blue} = cmb_accent_rgb;
            end else if (boost_fill && hud_en) begin
                {red, green, blue} = sync_abil[0] ? 16'hFFFF : 16'h47FE;
            end else if (boost_inner && hud_en) begin
                {red, green, blue} = 16'h10C4;
            end else if (boost_border && hud_en) begin
                {red, green, blue} = 16'hFEA0;
            end else if (ab_label_on && hud_en) begin
                {red, green, blue} = ab_active_px ? 16'h0000 : 16'hFFFF;
            end else if (ab_active_px && hud_en) begin
                {red, green, blue} = 16'h47FE;
            end else if (ab_any && hud_en) begin
                {red, green, blue} = 16'h2146;
            end else begin
                {red, green, blue} = bg_rgb;
            end
        end else begin
            {red, green, blue} = 16'h0000;
        end
    end

endmodule
