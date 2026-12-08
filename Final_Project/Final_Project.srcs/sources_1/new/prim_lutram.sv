`timescale 1ns / 1ps

module prim_lutram (
    input  logic        clk,
    input  logic        wr_en,
    input  logic [5:0]  wr_addr,
    input  logic [63:0] wr_data,

    input  logic [5:0]  rd_addr0,
    input  logic [5:0]  rd_addr1,
    input  logic [5:0]  rd_addr2,
    input  logic [5:0]  rd_addr3,

    output logic [63:0] rd_data0,
    output logic [63:0] rd_data1,
    output logic [63:0] rd_data2,
    output logic [63:0] rd_data3
);

    (* ram_style = "distributed" *) logic [63:0] mem [0:63];

    always_ff @(posedge clk) begin
        if (wr_en) begin
            mem[wr_addr] <= wr_data;
        end
        rd_data0 <= mem[rd_addr0];
        rd_data1 <= mem[rd_addr1];
        rd_data2 <= mem[rd_addr2];
        rd_data3 <= mem[rd_addr3];
    end

endmodule
