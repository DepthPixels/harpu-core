`timescale 1ns / 1ps

module sphere_shader (
    input  logic               clk,
    input  logic               reset,
    input  logic signed [15:0] norm_x,
    input  logic signed [15:0] norm_y,
    input  logic signed [15:0] norm_z,
    input  logic signed [15:0] light_dir_x,
    input  logic signed [15:0] light_dir_y,
    input  logic signed [15:0] light_dir_z,
    input  logic signed [15:0] half_x,
    input  logic signed [15:0] half_y,
    input  logic signed [15:0] half_z,
    input  logic        [1:0]  sphere_material,
    input  logic        [8:0]  ao_in,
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


    //
    // Stage 1A
    // Component Multiplications in Parallel (6 independent un-cascaded DSPs)
    //

    logic signed [31:0] p_lx, p_ly, p_lz;
    logic signed [31:0] p_hx, p_hy, p_hz;

    logic [8:0] st0_ao;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            p_lx <= 32'sd0;
            p_ly <= 32'sd0;
            p_lz <= 32'sd0;
            p_hx <= 32'sd0;
            p_hy <= 32'sd0;
            p_hz <= 32'sd0;
            st0_ao <= 9'd0;
        end else begin
            p_lx <= 32'(norm_x) * 32'(light_dir_x);
            p_ly <= 32'(norm_y) * 32'(light_dir_y);
            p_lz <= 32'(norm_z) * 32'(light_dir_z);
            p_hx <= 32'(norm_x) * 32'(half_x);
            p_hy <= 32'(norm_y) * 32'(half_y);
            p_hz <= 32'(norm_z) * 32'(half_z);
            st0_ao <= ao_in;
        end
    end

    //
    // Stage 1B
    // Fast Adder Tree Sum and Clamping into Stage 1 Registers
    //

    logic signed [31:0] dp_sum;
    logic signed [31:0] hdp_sum;
    logic signed [15:0] dp_comb;
    logic signed [15:0] hdp_comb;

    assign dp_sum  = p_lx + p_ly + p_lz;
    assign hdp_sum = p_hx + p_hy + p_hz;

    assign dp_comb  = 16'(dp_sum >>> 8);
    // Q2.14
    assign hdp_comb = 16'(hdp_sum >>> 2);

    logic signed [15:0] st1_dot;
    logic signed [15:0] st1_half;
    logic               st1_spec_valid;
    logic        [8:0]  st1_ao;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st1_dot        <= 16'sh0000;
            st1_half       <= 16'sh0000;
            st1_spec_valid <= 1'b0;
            st1_ao         <= 9'd0;
        end else begin
            st1_dot        <= dp_comb;
            st1_half       <= (hdp_comb[15] == 1'b0) ? hdp_comb : 16'sh0000;
            st1_spec_valid <= (dp_comb > 16'sh0000) && (hdp_comb[15] == 1'b0);
            st1_ao         <= st0_ao;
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
    logic signed [15:0] st2_s2;
    logic               st2_spec_valid;
    logic        [8:0]  st2_ao;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st2_dot        <= 16'sh0000;
            st2_s2         <= 16'sh0000;
            st2_spec_valid <= 1'b0;
            st2_ao         <= 9'd0;
        end else begin
            st2_dot        <= st1_dot;
            st2_s2         <= st1_spec_valid ? s2_comb : 16'sh0000;
            st2_spec_valid <= st1_spec_valid;
            st2_ao         <= st1_ao;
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
    logic signed [15:0] st3_s4;
    logic               st3_spec_valid;
    logic        [8:0]  st3_ao;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st3_dot        <= 16'sh0000;
            st3_s4         <= 16'sh0000;
            st3_spec_valid <= 1'b0;
            st3_ao         <= 9'd0;
        end else begin
            st3_dot        <= st2_dot;
            st3_s4         <= st2_spec_valid ? s4_comb : 16'sh0000;
            st3_spec_valid <= st2_spec_valid;
            st3_ao         <= st2_ao;
        end
    end

    //
    // Stage 4
    // Specular S8 = S4^2 (Registered to decouple DSP from RGB pack)
    //

    logic signed [31:0] s8_mult;
    logic signed [15:0] s8_comb;
    logic signed [15:0] st4_dot;
    logic signed [15:0] st4_s8;
    logic               st4_spec_valid;
    logic        [8:0]  st4_ao;

    // Q4.28
    assign s8_mult = 32'(st3_s4) * 32'(st3_s4);
    assign s8_comb = 16'(s8_mult >>> 20);

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st4_dot        <= 16'sh0000;
            st4_s8         <= 16'sh0000;
            st4_spec_valid <= 1'b0;
            st4_ao         <= 9'd0;
        end else begin
            st4_dot        <= st3_dot;
            st4_s8         <= st3_spec_valid ? s8_comb : 16'sh0000;
            st4_spec_valid <= st3_spec_valid;
            st4_ao         <= st3_ao;
        end
    end

    //
    // Stage 5
    // Diffuse, Ambient, Specular Clamping & 24-bit RGB Pack
    //

    logic        [7:0]  specular;
    logic        [7:0]  t; // diffuse factor
    logic        [7:0]  r_base, g_base, b_base;
    logic        [8:0]  r_sum, g_sum, b_sum;
    logic signed [8:0]  r_delta, g_delta, b_delta;
    logic        [7:0]  r_lit, g_lit, b_lit, r_shadow, g_shadow, b_shadow;
    logic        [7:0]  red, green, blue;

    always_comb begin
        if (st4_spec_valid) begin
            specular = (st4_s8 >= 16'sh0100) ? 8'd255 : ((st4_s8 > 16'sh0000) ? st4_s8[7:0] : 8'd0);
        end else begin
            specular = 8'd0;
        end

        t = clamp(st4_dot - (st4_dot >>> 2) + 64, 0, 255);
        //diffuse = (st4_dot >= 16'sh0100) ? 8'd255 : ((st4_dot > 16'sh0000) ? st4_dot[7:0] : 8'd0);

        case (sphere_material)
            2'b00: begin
                // Terracotta
                r_lit = 8'd255;
                g_lit = 8'd135;
                b_lit = 8'd25;
                r_shadow = 8'd58;
                g_shadow = 8'd22;
                b_shadow = 8'd62;
            end
            2'b01: begin
                // Turquoise
                r_lit = 8'd40;
                g_lit = 8'd235;
                b_lit = 8'd220;
                r_shadow = 8'd10;
                g_shadow = 8'd42;
                b_shadow = 8'd74;
            end
            2'b10: begin
                // Blue / Cobalt
                r_lit = 8'd35;
                g_lit = 8'd125;
                b_lit = 8'd255;
                r_shadow = 8'd14;
                g_shadow = 8'd22;
                b_shadow = 8'd68;
            end
            2'b11: begin
                // Grey
                r_lit = 8'd215;
                g_lit = 8'd202;
                b_lit = 8'd182;
                r_shadow = 8'd36;
                g_shadow = 8'd44;
                b_shadow = 8'd68;
            end
            default: begin
                r_lit = 8'd0;
                g_lit = 8'd0;
                b_lit = 8'd0;
                r_shadow = 8'd0;
                g_shadow = 8'd0;
                b_shadow = 8'd0;
            end
        endcase

        r_delta = clamp9($signed({1'b0, r_lit}) - $signed({1'b0, r_shadow}), -255, 255);
        g_delta = clamp9($signed({1'b0, g_lit}) - $signed({1'b0, g_shadow}), -255, 255);
        b_delta = clamp9($signed({1'b0, b_lit}) - $signed({1'b0, b_shadow}), -255, 255);

        r_base = $unsigned(8'($signed({1'b0, r_shadow}) + 9'((18'(r_delta) * 18'($signed({1'b0, t}))) >>> 8)));
        g_base = $unsigned(8'($signed({1'b0, g_shadow}) + 9'((18'(g_delta) * 18'($signed({1'b0, t}))) >>> 8)));
        b_base = $unsigned(8'($signed({1'b0, b_shadow}) + 9'((18'(b_delta) * 18'($signed({1'b0, t}))) >>> 8)));
    end

    //
    // Stage 5B: Register Base Color + Specular + AO before AO Multiply-Add
    //
    logic [7:0] st5_r_base, st5_g_base, st5_b_base, st5_specular;
    logic [8:0] st5_ao;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            st5_r_base   <= 8'd0;
            st5_g_base   <= 8'd0;
            st5_b_base   <= 8'd0;
            st5_specular <= 8'd0;
            st5_ao       <= 9'd0;
        end else begin
            st5_r_base   <= r_base;
            st5_g_base   <= g_base;
            st5_b_base   <= b_base;
            st5_specular <= specular;
            st5_ao       <= st4_ao;
        end
    end

    //
    // Stage 6 (Combinational): AO Modulation + Specular Add & Clamp
    //
    always_comb begin
        r_sum = 9'((17'(st5_r_base) * 17'(st5_ao)) >> 8) + 9'(st5_specular);
        g_sum = 9'((17'(st5_g_base) * 17'(st5_ao)) >> 8) + 9'(st5_specular);
        b_sum = 9'((17'(st5_b_base) * 17'(st5_ao)) >> 8) + 9'(st5_specular);

        red   = (r_sum > 9'd255) ? 8'd255 : r_sum[7:0];
        green = (g_sum > 9'd255) ? 8'd255 : g_sum[7:0];
        blue  = (b_sum > 9'd255) ? 8'd255 : b_sum[7:0];

        shaded_output = {red[7:3], green[7:2], blue[7:3]};
    end

endmodule
