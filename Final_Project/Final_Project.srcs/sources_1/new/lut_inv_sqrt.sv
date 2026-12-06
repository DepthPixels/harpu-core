`timescale 1ns / 1ps
// 64-entry Lookup Table for 1/sqrt(S) in unsigned Q0.16 format
// S range: S in [2.25, 5.03] (raw Q8.8 integer in [576, 1287])
// lut_addr = (S - 576) >> 4

module lut_inv_sqrt (
    input  logic        clka,
    input  logic [5:0]  addra,
    output logic [15:0] douta,
    output logic [15:0] douta_next
);

    localparam logic [15:0] LUT_DATA [0:63] = '{
        16'hA97E, 16'hA738, 16'hA508, 16'hA2EE, 16'hA0E8, 16'h9EF5, 16'h9D13, 16'h9B42,
        16'h9981, 16'h97CF, 16'h962B, 16'h9494, 16'h930A, 16'h918C, 16'h9019, 16'h8EB1,
        16'h8D53, 16'h8C00, 16'h8AB5, 16'h8974, 16'h883B, 16'h870B, 16'h85E2, 16'h84C1,
        16'h83A7, 16'h8293, 16'h8187, 16'h8081, 16'h7F81, 16'h7E87, 16'h7D92, 16'h7CA3,
        16'h7BB9, 16'h7AD5, 16'h79F5, 16'h791A, 16'h7843, 16'h7771, 16'h76A3, 16'h75D9,
        16'h7514, 16'h7452, 16'h7393, 16'h72D9, 16'h7221, 16'h716E, 16'h70BD, 16'h7010,
        16'h6F66, 16'h6EBE, 16'h6E1A, 16'h6D78, 16'h6CDA, 16'h6C3D, 16'h6BA4, 16'h6B0D,
        16'h6A78, 16'h69E6, 16'h6956, 16'h68C9, 16'h683E, 16'h67B4, 16'h672D, 16'h66A8
    };

    assign douta      = LUT_DATA[addra];
    assign douta_next = (addra == 6'd63) ? LUT_DATA[63] : LUT_DATA[addra + 6'd1];

endmodule

// 256-entry Lookup Table for 1/sqrt(m) in unsigned Q0.16 format (for vec3_normalize)
// m is Q2.6 normalized mantissa: m in [64, 255] represents [1.0, 3.984375]
// Entry i = round(65536 / sqrt((i + 0.5) / 64.0)) for i in [64..255], 16'hFFFF for i < 64
module lut_inv_sqrt_vec3 (
    input  logic [7:0]  addr,
    output logic [15:0] dout
);

    localparam logic [15:0] LUT_DATA [0:255] = '{
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF, 16'hFFFF,
        16'hFF01, 16'hFD0D, 16'hFB24, 16'hF946, 16'hF773, 16'hF5A9, 16'hF3EA, 16'hF234,
        16'hF087, 16'hEEE2, 16'hED46, 16'hEBB3, 16'hEA27, 16'hE8A3, 16'hE727, 16'hE5B1,
        16'hE443, 16'hE2DB, 16'hE17A, 16'hE020, 16'hDECB, 16'hDD7C, 16'hDC34, 16'hDAF1,
        16'hD9B3, 16'hD87B, 16'hD748, 16'hD61A, 16'hD4F1, 16'hD3CD, 16'hD2AD, 16'hD192,
        16'hD07B, 16'hCF69, 16'hCE5A, 16'hCD50, 16'hCC4A, 16'hCB48, 16'hCA49, 16'hC94F,
        16'hC858, 16'hC764, 16'hC674, 16'hC587, 16'hC49D, 16'hC3B7, 16'hC2D4, 16'hC1F4,
        16'hC116, 16'hC03C, 16'hBF65, 16'hBE90, 16'hBDBE, 16'hBCEF, 16'hBC23, 16'hBB59,
        16'hBA91, 16'hB9CC, 16'hB90A, 16'hB84A, 16'hB78C, 16'hB6D0, 16'hB617, 16'hB560,
        16'hB4AB, 16'hB3F8, 16'hB347, 16'hB298, 16'hB1EB, 16'hB140, 16'hB097, 16'hAFF0,
        16'hAF4B, 16'hAEA7, 16'hAE06, 16'hAD66, 16'hACC8, 16'hAC2B, 16'hAB90, 16'hAAF7,
        16'hAA5F, 16'hA9C9, 16'hA934, 16'hA8A1, 16'hA810, 16'hA77F, 16'hA6F1, 16'hA663,
        16'hA5D8, 16'hA54D, 16'hA4C4, 16'hA43C, 16'hA3B6, 16'hA330, 16'hA2AC, 16'hA22A,
        16'hA1A8, 16'hA128, 16'hA0A9, 16'hA02B, 16'h9FAE, 16'h9F32, 16'h9EB7, 16'h9E3E,
        16'h9DC6, 16'h9D4E, 16'h9CD8, 16'h9C63, 16'h9BEF, 16'h9B7B, 16'h9B09, 16'h9A98,
        16'h9A28, 16'h99B8, 16'h994A, 16'h98DD, 16'h9870, 16'h9804, 16'h979A, 16'h9730,
        16'h96C7, 16'h965E, 16'h95F7, 16'h9591, 16'h952B, 16'h94C6, 16'h9462, 16'h93FF,
        16'h939C, 16'h933A, 16'h92D9, 16'h9279, 16'h9219, 16'h91BB, 16'h915D, 16'h90FF,
        16'h90A3, 16'h9047, 16'h8FEB, 16'h8F91, 16'h8F37, 16'h8EDD, 16'h8E85, 16'h8E2D,
        16'h8DD5, 16'h8D7E, 16'h8D28, 16'h8CD3, 16'h8C7E, 16'h8C2A, 16'h8BD6, 16'h8B83,
        16'h8B30, 16'h8ADE, 16'h8A8D, 16'h8A3C, 16'h89EB, 16'h899C, 16'h894C, 16'h88FE,
        16'h88AF, 16'h8862, 16'h8815, 16'h87C8, 16'h877C, 16'h8730, 16'h86E5, 16'h869A,
        16'h8650, 16'h8606, 16'h85BD, 16'h8574, 16'h852C, 16'h84E4, 16'h849D, 16'h8456,
        16'h840F, 16'h83C9, 16'h8384, 16'h833F, 16'h82FA, 16'h82B5, 16'h8271, 16'h822E,
        16'h81EB, 16'h81A8, 16'h8166, 16'h8124, 16'h80E2, 16'h80A1, 16'h8060, 16'h8020
    };

    assign dout = LUT_DATA[addr];

endmodule
