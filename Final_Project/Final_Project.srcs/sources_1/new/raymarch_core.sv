`timescale 1ns / 1ps

module raymarch_core (
    input  logic        clk,
    input  logic        reset, // Async high reset

    input  logic        carve_en,
    input  logic signed [15:0] carve_x,
    input  logic signed [15:0] carve_y,
    input  logic signed [15:0] carve_z,
    input  logic signed [15:0] origin_x,
    input  logic signed [15:0] origin_y,
    input  logic signed [15:0] origin_z,
    input  logic signed [15:0] char_x,
    input  logic signed [15:0] char_y,
    input  logic signed [15:0] char_z,
    input  logic        [7:0]  char_yaw,
    input  logic signed [15:0] char_sin_yaw,
    input  logic signed [15:0] char_cos_yaw,
    input  logic        [7:0]  char_speed,
    input  logic               boost_fov = 1'b0,
    input  logic signed [15:0] land_x,
    input  logic signed [15:0] land_z,
    input  logic signed [15:0] shockwave_r,
    input  logic        [7:0]  mon_rise,
    input  logic        [7:0]  mon_wet,
    input  logic        [7:0]  p_carve_en,
    input  logic signed [15:0] p_carve_x [0:7],
    input  logic signed [15:0] p_carve_y [0:7],
    input  logic signed [15:0] p_carve_z [0:7],
    output logic        [11:0] bin_bram_addr,
    input  logic        [31:0] bin_bram_dout,
    input  logic               prim_wr_en,
    input  logic        [5:0]  prim_wr_addr,
    input  logic        [63:0] prim_wr_data,
    input  logic        [7:0]  cam_yaw,
    input  logic        [7:0]  cam_pitch,
    input  logic        [7:0]  cam_roll,
    input  logic signed [15:0] light_dir_x,
    input  logic signed [15:0] light_dir_y,
    input  logic signed [15:0] light_dir_z,
    input  logic signed [15:0] half_x,
    input  logic signed [15:0] half_y,
    input  logic signed [15:0] half_z,
    input  logic signed [15:0] carve_radius,
    input  logic signed [15:0] water_radius,
    input  logic        [1:0]  sphere_material,
    input  logic        [1:0]  surface_mode,
    input  logic        [1:0]  tool_shape,
    input  logic        [7:0]  anim_phase,
    input  logic        [8:0]  wave_phase,
    input  logic        [2:0]  crest_h0,
    input  logic        [2:0]  crest_h1,
    input  logic        [2:0]  crest_h2,
    input  logic        [3:0]  wave_ext = 4'd0,
    input  logic        [1:0]  wave_ext_id = 2'd3,
    input  logic signed [15:0] ramp_x = 16'sd0,
    input  logic signed [15:0] ramp_z = 16'sd0,
    input  logic        [7:0]  ramp_h = 8'd0,
    input  logic        [2:0]  ramp_dir = 3'd2,
    input  logic signed [15:0] arc_x = 16'sd0,
    input  logic signed [15:0] arc_z = 16'sd0,
    input  logic        [7:0]  arc_depth = 8'd0,
    input  logic        [2:0]  arc_dir = 3'd2,
    input  logic        [7:0]  anim_slow,
    input  logic signed [7:0] char_pitch,
    input  logic signed [7:0] char_roll,
    input  logic        [1:0] cam_pitch_frac = 2'd0,
    input  logic        [3:0] cam_roll_frac = 4'd0,
    input  logic        [3:0] cam_yaw_frac = 4'd0,
    input  logic [1:0] debug_view_mode,
    input  logic [7:0] orb_r = 8'd112,
    input  logic       relic_en = 1'b1,
    input  logic signed [15:0] relic_x = 16'sd0,
    input  logic signed [15:0] relic_y = 16'sh0166,
    input  logic signed [15:0] relic_z = 16'sh0480,
    input logic signed [15:0] fish_x = 16'sd0,
    input logic signed [15:0] fish_z = 16'sd0,
    input logic [7:0] fish_yaw = 8'd0,
    input logic [3:0] gates_cleared = 4'd0,

    output logic [16:0] fb_addr,
    output logic [15:0] fb_din,
    output logic        fb_we,
    output logic        frame_done
);


    // FSM Declaration and data

    typedef enum logic [2:0] {
        S_MARCH,
        S_NORM0,
        S_NORM1,
        S_NORM2,
        S_NORM3,
        S_NORM_WAIT,
        S_AO,
        S_SHADOW
    } slot_state_t;

    function logic signed [15:0] sat16(input logic signed [31:0] v);
        begin
            if (v > 32'sh00007FFF)      sat16 = 16'sh7FFF;
            else if (v < 32'shFFFF8000) sat16 = 16'sh8000;
            else                        sat16 = v[15:0];
        end
    endfunction

    (* max_fanout = 32 *) logic [3:0] issue_ptr;

    slot_state_t slot_state [0:15];
    logic [15:0] slot_active;

    logic signed [15:0] slot_hit_x [0:15];
    logic signed [15:0] slot_hit_y [0:15];
    logic signed [15:0] slot_hit_z [0:15];
    logic signed [15:0] slot_nx    [0:15];
    logic signed [15:0] slot_ny    [0:15];
    logic signed [15:0] slot_nz    [0:15];
    logic signed [15:0] slot_norm_x [0:15];
    logic signed [15:0] slot_norm_y [0:15];
    logic signed [15:0] slot_norm_z [0:15];
    logic signed [15:0] slot_sh_t [0:15];
    logic signed [15:0] slot_sh_px [0:15];
    logic signed [15:0] slot_sh_py [0:15];
    logic signed [15:0] slot_sh_pz [0:15];
    logic        [3:0]  slot_mat_id [0:15];
    logic        [7:0]  slot_wave_blend [0:15];
    logic        [8:0]  slot_ao [0:15];
    logic        [4:0]  slot_sh_steps [0:15];
    
    // Per-slot registers for underwater handling
    logic slot_underwater [0:15];
    logic signed [15:0] slot_water_t [0:15];
    
    // Pipeline sideband for underwater handling
    logic pipe_underwater;
    logic [7:0] pipe_water_depth;


    //
    // Section 1
    // Pixel Feeder and Ray FIFO
    //

    logic [8:0]  gen_x;
    logic [7:0]  gen_y;
    logic [16:0] pixels_fed;
    logic [16:0] pixels_spawn_count;

    // wires for ray_gen
    logic        ray_gen_in_valid;
    logic        ray_valid;
    logic signed [15:0] ray_dir_x_in;
    logic signed [15:0] ray_dir_y_in;
    logic signed [15:0] ray_dir_z_in;

    // Pipeline for Raygen (6-cycle delay)
    logic [8:0]  ray_x_pipe [0:7];
    logic [7:0]  ray_y_pipe [0:7];
    logic [8:0]  ray_x_aligned;
    logic [7:0]  ray_y_aligned;

    assign ray_x_aligned = ray_x_pipe[7];
    assign ray_y_aligned = ray_y_pipe[7];

    // 16 deep FIFO for Raygen
    logic [8:0]  fifo_x [0:15];
    logic [7:0]  fifo_y [0:15];
    logic [3:0]  fifo_wr_ptr;
    logic [3:0]  fifo_rd_ptr;
    logic [4:0]  fifo_count;
    logic signed [15:0] fifo_dx [0:15];
    logic signed [15:0] fifo_dy [0:15];
    logic signed [15:0] fifo_dz [0:15];

    // Section 2 Connection Wires
    logic fifo_empty;
    logic can_feed;
    logic fifo_wr;
    logic fifo_rd;
    logic [8:0]  fifo_head_x;
    logic [7:0]  fifo_head_y;
    logic signed [15:0] fifo_head_dx;
    logic signed [15:0] fifo_head_dy;
    logic signed [15:0] fifo_head_dz;

    always_comb begin
        fifo_empty = (fifo_count == 5'd0);
        can_feed = ((fifo_count <= 5'd5) && (pixels_fed < 17'd76800));
        ray_gen_in_valid = can_feed;
        fifo_wr = ray_valid;
        fifo_rd = ((!slot_active[issue_ptr]) && (!fifo_empty) && (pixels_spawn_count < 17'd76800));
        frame_done = ((pixels_spawn_count == 17'd76800) && (slot_active == 16'd0));

        fifo_head_x = fifo_x[fifo_rd_ptr];
        fifo_head_y = fifo_y[fifo_rd_ptr];
        fifo_head_dx = fifo_dx[fifo_rd_ptr];
        fifo_head_dy = fifo_dy[fifo_rd_ptr];
        fifo_head_dz = fifo_dz[fifo_rd_ptr];
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            gen_x <= 9'd0;
            gen_y <= 8'd0;
            pixels_fed <= 17'd0;
            fifo_wr_ptr <= 4'd0;
            fifo_rd_ptr <= 4'd0;
            fifo_count <= 5'd0;

            for (int i = 0; i < 8; i++) begin
                ray_x_pipe[i] <= 9'd0;
                ray_y_pipe[i] <= 8'd0;
            end
        end else if (frame_done) begin  // Also reset on frame_done to prep for next frame
            gen_x <= 9'd0;
            gen_y <= 8'd0;
            pixels_fed <= 17'd0;
            fifo_wr_ptr <= 4'd0;
            fifo_rd_ptr <= 4'd0;
            fifo_count <= 5'd0;

            for (int i = 0; i < 8; i++) begin
                ray_x_pipe[i] <= 9'd0;
                ray_y_pipe[i] <= 8'd0;
            end
        end else begin
            // The next pixel is fed simultaneously so update the counters and prep the next pixel
            if (can_feed) begin
                pixels_fed <= pixels_fed + 17'd1;
                if (gen_x == 9'd319) begin
                    gen_x <= 9'd0;
                    gen_y <= (gen_y == 8'd239) ? 8'd0 : gen_y + 8'd1;
                end else begin
                    gen_x <= gen_x + 9'd1;
                end
            end

            // Update FIFO Write Pointers and Data
            if (fifo_wr) begin
                fifo_x[fifo_wr_ptr] <= ray_x_aligned;
                fifo_y[fifo_wr_ptr] <= ray_y_aligned;
                fifo_dx[fifo_wr_ptr] <= ray_dir_x_in;
                fifo_dy[fifo_wr_ptr] <= ray_dir_y_in;
                fifo_dz[fifo_wr_ptr] <= ray_dir_z_in;

                fifo_wr_ptr <= fifo_wr_ptr + 4'd1;
            end

            // Update fifo_rd_ptr
            if (fifo_rd) begin
                fifo_rd_ptr <= fifo_rd_ptr + 4'd1;
            end

            // Update FIFO count
            case ({fifo_wr, fifo_rd})
                2'b01: fifo_count <= fifo_count - 5'd1;
                2'b10: fifo_count <= fifo_count + 5'd1;
                default: fifo_count <= fifo_count;
            endcase

            // Pipeline ray_x and ray_y
            ray_x_pipe[0] <= gen_x;
            ray_y_pipe[0] <= gen_y;
            for (int i = 0; i < 7; i++) begin
                ray_x_pipe[i+1] <= ray_x_pipe[i];
                ray_y_pipe[i+1] <= ray_y_pipe[i];
            end
        end
    end

    // Raygen Instantiation
    ray_gen ray_gen_inst (
        .clk(clk),
        .reset(reset),
        .drawX({1'b0, gen_x}),
        .drawY({2'b0, gen_y}),
        .in_valid(ray_gen_in_valid),
        .ray_dir_x(ray_dir_x_in),
        .ray_dir_y(ray_dir_y_in),
        .ray_dir_z(ray_dir_z_in),
        .cam_yaw(cam_yaw),
        .cam_pitch(cam_pitch),
        .cam_roll(cam_roll),
        .cam_pitch_frac(cam_pitch_frac),
        .cam_roll_frac(cam_roll_frac),
        .cam_yaw_frac(cam_yaw_frac),
        .fpv_boost(boost_fov),
        .ray_valid(ray_valid)
    );


    //
    // Section 2
    // Ray Marching and SDF Scene Evaluation - 16 Slot Wavefront Core
    //

    // Constants
    localparam logic signed [15:0] ray_t_min = 16'sh0100;
    localparam logic signed [15:0] ray_t_max = 16'sh6000;
    localparam logic signed [15:0] NORM_EPS = 16'sh0004;
    localparam logic [15:0] MAX_STEP_CNT = 16'sd96;

    // Marching Slots
    logic [8:0]  slot_render_x [0:15]; // Screen Coords
    logic [7:0]  slot_render_y [0:15];
    logic [15:0] slot_step_cnt [0:15]; // Step Count
    logic signed [15:0] slot_ray_dx [0:15]; // Ray Directions
    logic signed [15:0] slot_ray_dy [0:15];
    logic signed [15:0] slot_ray_dz [0:15];
    logic signed [15:0] slot_ray_t [0:15]; // Ray Marching Distance

    // SDF Scene Connection Wires
    logic sdf_in_valid;
    logic sdf_valid;
    logic is_ground_hit;
    logic [3:0]  sdf_mat_id_out;
    logic [7:0]  sdf_wave_blend_out;
    logic [1:0]  sdf_water_foam_out;
    logic [3:0]  ray_tag_in;
    logic [3:0]  ray_tag_out;
    logic signed [15:0] sdf_pos_x;
    logic signed [15:0] sdf_pos_y;
    logic signed [15:0] sdf_pos_z;
    logic signed [15:0] sdf_pos_x_out;
    logic signed [15:0] sdf_pos_y_out;
    logic signed [15:0] sdf_pos_z_out;
    logic signed [15:0] sdf_dist;
    logic signed [15:0] sdf_grad_x;
    logic signed [15:0] sdf_grad_y;
    logic signed [15:0] sdf_grad_z;

    // Normalizer Connection Wires
    logic norm_in_valid;
    logic norm_out_valid;
    logic [3:0]  norm_tag_in;
    logic [3:0]  norm_tag_out;
    logic signed [15:0] norm_in_x;
    logic signed [15:0] norm_in_y;
    logic signed [15:0] norm_in_z;
    logic signed [15:0] norm_out_x;
    logic signed [15:0] norm_out_y;
    logic signed [15:0] norm_out_z;

    // Retire Connections to Section 3
    logic pipe_we;
    logic pipe_hit;
    logic [3:0]  pipe_mat_id;
    logic [7:0]  pipe_wave_blend;
    logic [8:0]  pipe_ao;
    logic pipe_in_shadow;
    logic [16:0] pipe_addr;
    logic signed [15:0] pipe_ray_t;
    logic signed [15:0] pipe_ray_dir_x;
    logic signed [15:0] pipe_ray_dir_y;
    logic signed [15:0] pipe_ray_dir_z;
    logic [15:0] pipe_steps;
    logic signed [15:0] pipe_norm_x;
    logic signed [15:0] pipe_norm_y;
    logic signed [15:0] pipe_norm_z;
    logic signed [15:0] pipe_hit_x;
    logic signed [15:0] pipe_hit_z;
    logic signed [7:0]  slot_water_gx [0:15];
    logic signed [7:0]  slot_water_gz [0:15];
    logic        [7:0]  slot_water_wx [0:15];
    logic        [7:0]  slot_water_wz [0:15];
    logic [1:0]  slot_water_foam [0:15];
    logic signed [7:0]  pipe_water_gx;
    logic signed [7:0]  pipe_water_gz;
    logic        [7:0]  pipe_water_wx;
    logic        [7:0]  pipe_water_wz;
    logic [1:0]  pipe_water_foam;

    // Pre-muxed ray direction 1 cycle ahead of issue_ptr (removes 16:1 LUT mux before DSP MACC)
    logic [3:0]         issue_ptr_next;
    assign issue_ptr_next = issue_ptr + 4'd1;
    logic signed [15:0] next_ray_dx, next_ray_dy, next_ray_dz;
    logic signed [15:0] next_ray_t;

    logic [7:0] uw_depth_comb;
    always_comb begin
        logic signed [15:0] uw_dt, uw_scaled;
        uw_dt     = slot_ray_t[ray_tag_out] - slot_water_t[ray_tag_out];
        uw_scaled = (uw_dt >>> 2) + (uw_dt >>> 3) + (uw_dt >>> 5);
        if (uw_scaled <= 16'sh0000)
            uw_depth_comb = 8'd0;
        else if (uw_scaled >= 16'sh00FF)
            uw_depth_comb = 8'd255;
        else
            uw_depth_comb = uw_scaled[7:0];
    end

    logic signed [15:0] hit_thresh_comb;
    always_comb begin
        logic signed [15:0] t_scaled;
        t_scaled = slot_ray_t[ray_tag_out] >>> 6;
        hit_thresh_comb = 16'sh0008 + ((t_scaled > 16'sd96) ? 16'sd96 : t_scaled);
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            issue_ptr <= 4'd0;
            slot_active <= 16'd0;
            pixels_spawn_count <= 17'd0;
            sdf_in_valid <= 1'b0;
            ray_tag_in <= 4'd0;
            norm_in_valid <= 1'b0;
            pipe_we <= 1'b0;
            pipe_hit <= 1'b0;
            pipe_addr <= 17'd0;
            pipe_ao <= 9'd0;
            pipe_in_shadow <= 1'b0;
            next_ray_dx <= 16'sh0000;
            next_ray_dy <= 16'sh0000;
            next_ray_dz <= 16'sh0100;
            next_ray_t <= ray_t_min;

            sdf_pos_x <= 16'sd0;
            sdf_pos_y <= 16'sd0;
            sdf_pos_z <= 16'sd0;
            
            for (int i = 0; i < 16; i++) begin
                slot_state[i] <= S_MARCH;
                slot_underwater[i] <= 1'b0;
                slot_water_t[i] <= 16'sh0000;
            end
        end else begin
            issue_ptr   <= issue_ptr_next;
            next_ray_dx <= slot_ray_dx[issue_ptr_next];
            next_ray_dy <= slot_ray_dy[issue_ptr_next];
            next_ray_dz <= slot_ray_dz[issue_ptr_next];
            if (sdf_valid && (ray_tag_out == issue_ptr_next) && (slot_state[ray_tag_out] == S_MARCH)) begin
                if (sdf_dist < hit_thresh_comb && sdf_mat_id_out == 4'd1 && !slot_underwater[ray_tag_out] && (sdf_dist < 16'sh0000))
                    next_ray_t <= slot_ray_t[issue_ptr_next] + 16'sh0020;
                else
                    next_ray_t <= slot_ray_t[issue_ptr_next] + ((sdf_dist > 16'sh4000) ? 16'sh1000 : (sdf_dist >>> 2));
            end else begin
                next_ray_t <= slot_ray_t[issue_ptr_next];
            end
            if (frame_done) pixels_spawn_count <= 17'd0;

            // Issue new rays
            if (slot_active[issue_ptr] == 1'b1) begin // This slot is active so continue marching it
                ray_tag_in <= issue_ptr;
                
                case (slot_state[issue_ptr]) // This isn't state management, just grouping the SDF stuff here
                    S_MARCH: begin
                        sdf_pos_x <= sat16(((32'(origin_x) <<< 8) + (32'(next_ray_dx) * 32'(next_ray_t))) >>> 8);
                        sdf_pos_y <= sat16(((32'(origin_y) <<< 8) + (32'(next_ray_dy) * 32'(next_ray_t))) >>> 8);
                        sdf_pos_z <= sat16(((32'(origin_z) <<< 8) + (32'(next_ray_dz) * 32'(next_ray_t))) >>> 8);

                        sdf_in_valid <= 1'b1;
                    end
                    S_NORM0: begin
                        sdf_pos_x <= slot_hit_x[issue_ptr] + NORM_EPS;
                        sdf_pos_y <= slot_hit_y[issue_ptr] - NORM_EPS;
                        sdf_pos_z <= slot_hit_z[issue_ptr] - NORM_EPS;

                        sdf_in_valid <= 1'b1;
                    end
                    S_NORM1: begin
                        sdf_pos_x <= slot_hit_x[issue_ptr] - NORM_EPS;
                        sdf_pos_y <= slot_hit_y[issue_ptr] - NORM_EPS;
                        sdf_pos_z <= slot_hit_z[issue_ptr] + NORM_EPS;

                        sdf_in_valid <= 1'b1;
                    end
                    S_NORM2: begin
                        sdf_pos_x <= slot_hit_x[issue_ptr] - NORM_EPS;
                        sdf_pos_y <= slot_hit_y[issue_ptr] + NORM_EPS;
                        sdf_pos_z <= slot_hit_z[issue_ptr] - NORM_EPS;

                        sdf_in_valid <= 1'b1;
                    end
                    S_NORM3: begin
                        sdf_pos_x <= slot_hit_x[issue_ptr] + NORM_EPS;
                        sdf_pos_y <= slot_hit_y[issue_ptr] + NORM_EPS;
                        sdf_pos_z <= slot_hit_z[issue_ptr] + NORM_EPS;

                        sdf_in_valid <= 1'b1;
                    end
                    S_NORM_WAIT: begin
                        sdf_in_valid <= 1'b0;
                    end
                    S_AO: begin
                        sdf_pos_x <= slot_hit_x[issue_ptr] + (slot_norm_x[issue_ptr] >>> 3);
                        sdf_pos_y <= slot_hit_y[issue_ptr] + (slot_norm_y[issue_ptr] >>> 3);
                        sdf_pos_z <= slot_hit_z[issue_ptr] + (slot_norm_z[issue_ptr] >>> 3);

                        sdf_in_valid <= 1'b1;
                    end
                    S_SHADOW: begin
                        sdf_pos_x    <= slot_sh_px[issue_ptr];
                        sdf_pos_y    <= slot_sh_py[issue_ptr];
                        sdf_pos_z    <= slot_sh_pz[issue_ptr];
                        sdf_in_valid <= 1'b1;
                    end
                    default: begin
                        sdf_in_valid <= 1'b0;
                    end
                endcase
            end else if (fifo_rd) begin // This slot isn't active so spawn one
                slot_render_x[issue_ptr] <= fifo_head_x;
                slot_render_y[issue_ptr] <= fifo_head_y;
                slot_ray_dx[issue_ptr] <= fifo_head_dx;
                slot_ray_dy[issue_ptr] <= fifo_head_dy;
                slot_ray_dz[issue_ptr] <= fifo_head_dz;
                slot_ray_t[issue_ptr] <= ray_t_min;
                slot_step_cnt[issue_ptr] <= 16'd0;
                slot_state[issue_ptr] <= S_MARCH;
                slot_active[issue_ptr] <= 1'b1;
                slot_underwater[issue_ptr] <= 1'b0;
                slot_water_t[issue_ptr] <= 16'sh0000;
                
                sdf_pos_x <= origin_x + fifo_head_dx;
                sdf_pos_y <= origin_y + fifo_head_dy;
                sdf_pos_z <= origin_z + fifo_head_dz;
                
                sdf_in_valid <= 1'b1;
                ray_tag_in <= issue_ptr;
                pixels_spawn_count <= pixels_spawn_count + 17'd1;
            end else begin
                sdf_in_valid <= 1'b0;
            end

            // Return from SDF and Normalizer
            pipe_we <= 1'b0;
            norm_in_valid <= 1'b0;

            if (sdf_valid) begin
                case (slot_state[ray_tag_out])
                    S_MARCH: begin
                        if (sdf_dist < hit_thresh_comb) begin
                            if ((sdf_mat_id_out == 4'd1) && !slot_underwater[ray_tag_out]) begin
                                if (sdf_dist < 16'sh0000) begin
                                    slot_underwater[ray_tag_out] <= 1'b1;
                                    slot_water_t[ray_tag_out]    <= slot_ray_t[ray_tag_out];
                                    slot_wave_blend[ray_tag_out] <= sdf_wave_blend_out;
                                    slot_water_gx[ray_tag_out]   <= sdf_grad_x[9:2];
                                    slot_water_gz[ray_tag_out]   <= sdf_grad_z[9:2];
                                    slot_water_wx[ray_tag_out]   <= sdf_pos_x_out[8:1];
                                    slot_water_wz[ray_tag_out]   <= sdf_pos_z_out[8:1];
                                    slot_water_foam[ray_tag_out] <= sdf_water_foam_out;
                                    slot_ray_t[ray_tag_out]      <= slot_ray_t[ray_tag_out] + 16'sh0020;
                                end else begin
                                    slot_ray_t[ray_tag_out]      <= slot_ray_t[ray_tag_out] + ((sdf_dist > 16'sh0010) ? (sdf_dist >>> 2) : 16'sh0004);
                                    slot_step_cnt[ray_tag_out]   <= slot_step_cnt[ray_tag_out] + 16'd1;
                                end
                            end else begin
                                slot_hit_x[ray_tag_out]      <= sdf_pos_x_out;
                                slot_hit_y[ray_tag_out]      <= sdf_pos_y_out;
                                slot_hit_z[ray_tag_out]      <= sdf_pos_z_out;
                                slot_mat_id[ray_tag_out]     <= sdf_mat_id_out;
                                slot_wave_blend[ray_tag_out] <= sdf_wave_blend_out;

                                slot_nx[ray_tag_out] <= 16'sh0000;
                                slot_ny[ray_tag_out] <= 16'sh0000;
                                slot_nz[ray_tag_out] <= 16'sh0000;

                                slot_state[ray_tag_out] <= S_NORM0;

                                if (is_ground_hit == 1'b1) begin
                                    slot_nx[ray_tag_out] <= sdf_grad_x;
                                    slot_ny[ray_tag_out] <= sdf_grad_y;
                                    slot_nz[ray_tag_out] <= sdf_grad_z;

                                    norm_in_x <= sdf_grad_x;
                                    norm_in_y <= sdf_grad_y;
                                    norm_in_z <= sdf_grad_z;

                                    norm_tag_in   <= ray_tag_out;
                                    norm_in_valid <= 1'b1;

                                    slot_state[ray_tag_out] <= S_NORM_WAIT;
                                end
                            end
                        end else if (slot_ray_t[ray_tag_out] >= ray_t_max || slot_ray_t[ray_tag_out] < 16'sd0 || slot_step_cnt[ray_tag_out] >= MAX_STEP_CNT ||
                                     (slot_underwater[ray_tag_out] && (slot_ray_t[ray_tag_out] - slot_water_t[ray_tag_out] > 16'sh0400))) begin
                            logic submerged_miss;
                            submerged_miss = slot_underwater[ray_tag_out] && (sdf_pos_y_out < 16'sh0280) && ((slot_ray_t[ray_tag_out] - slot_water_t[ray_tag_out]) <= 16'sh0400);
                            pipe_we         <= 1'b1;
                            pipe_hit        <= submerged_miss;
                            pipe_addr       <= ({1'b0, slot_render_y[ray_tag_out], 8'b0} + {3'b0, slot_render_y[ray_tag_out], 6'b0} + {8'b0, slot_render_x[ray_tag_out]});
                            pipe_mat_id     <= 4'd3;
                            pipe_wave_blend <= slot_wave_blend[ray_tag_out];
                            pipe_ao         <= 9'd255;
                            pipe_in_shadow  <= 1'b0;
                            pipe_norm_x     <= 16'sh0000;
                            pipe_norm_y     <= 16'sh0100;
                            pipe_norm_z     <= 16'sh0000;
                            pipe_ray_t      <= slot_ray_t[ray_tag_out];
                            pipe_ray_dir_x  <= slot_ray_dx[ray_tag_out];
                            pipe_ray_dir_y  <= slot_ray_dy[ray_tag_out];
                            pipe_ray_dir_z  <= slot_ray_dz[ray_tag_out];
                            pipe_steps      <= slot_step_cnt[ray_tag_out];
                            pipe_water_depth <= submerged_miss ? 8'd255 : 8'd0;
                            pipe_underwater  <= submerged_miss;
                            pipe_water_gx    <= slot_water_gx[ray_tag_out];
                            pipe_water_gz    <= slot_water_gz[ray_tag_out];
                            pipe_water_wx    <= slot_water_wx[ray_tag_out];
                            pipe_water_wz    <= slot_water_wz[ray_tag_out];
                            pipe_water_foam <= submerged_miss ? slot_water_foam[ray_tag_out] : 2'd0;

                            slot_active[ray_tag_out] <= 1'b0;
                        end else begin
                            logic signed [15:0] m_step;
                            m_step = (sdf_dist > 16'sh4000) ? 16'sh1000 : (sdf_dist >>> 2);
                            slot_ray_t[ray_tag_out]    <= slot_ray_t[ray_tag_out] + m_step;
                            slot_step_cnt[ray_tag_out] <= slot_step_cnt[ray_tag_out] + 16'd1;
                        end
                    end
                    S_NORM0: begin
                        slot_nx[ray_tag_out] <= slot_nx[ray_tag_out] + sdf_dist;
                        slot_ny[ray_tag_out] <= slot_ny[ray_tag_out] - sdf_dist;
                        slot_nz[ray_tag_out] <= slot_nz[ray_tag_out] - sdf_dist;

                        slot_state[ray_tag_out] <= S_NORM1;
                    end
                    S_NORM1: begin
                        slot_nx[ray_tag_out] <= slot_nx[ray_tag_out] - sdf_dist;
                        slot_ny[ray_tag_out] <= slot_ny[ray_tag_out] - sdf_dist;
                        slot_nz[ray_tag_out] <= slot_nz[ray_tag_out] + sdf_dist;

                        slot_state[ray_tag_out] <= S_NORM2;
                    end
                    S_NORM2: begin
                        slot_nx[ray_tag_out] <= slot_nx[ray_tag_out] - sdf_dist;
                        slot_ny[ray_tag_out] <= slot_ny[ray_tag_out] + sdf_dist;
                        slot_nz[ray_tag_out] <= slot_nz[ray_tag_out] - sdf_dist;

                        slot_state[ray_tag_out] <= S_NORM3;
                    end
                    S_NORM3: begin
                        norm_in_x <= slot_nx[ray_tag_out] + sdf_dist;
                        norm_in_y <= slot_ny[ray_tag_out] + sdf_dist;
                        norm_in_z <= slot_nz[ray_tag_out] + sdf_dist;

                        norm_tag_in <= ray_tag_out;
                        norm_in_valid <= 1'b1;

                        slot_state[ray_tag_out] <= S_NORM_WAIT;
                    end
                    S_NORM_WAIT: begin
                        // Wait for Normalizer to return
                    end
                    S_AO: begin
                        slot_sh_t[ray_tag_out]     <= 16'sh0040;
                        slot_sh_px[ray_tag_out]    <= sat16(32'(slot_hit_x[ray_tag_out]) + (32'(slot_norm_x[ray_tag_out]) >>> 3) + (32'(light_dir_x) >>> 2));
                        slot_sh_py[ray_tag_out]    <= sat16(32'(slot_hit_y[ray_tag_out]) + (32'(slot_norm_y[ray_tag_out]) >>> 3) + (32'(light_dir_y) >>> 2));
                        slot_sh_pz[ray_tag_out]    <= sat16(32'(slot_hit_z[ray_tag_out]) + (32'(slot_norm_z[ray_tag_out]) >>> 3) + (32'(light_dir_z) >>> 2));
                        slot_sh_steps[ray_tag_out] <= 4'd0;
                        if (slot_ray_t[ray_tag_out] > 16'sh0800) begin
                            pipe_we <= 1'b1;
                            pipe_hit <= 1'b1;
                            pipe_addr <= ({1'b0, slot_render_y[ray_tag_out], 8'b0} + {3'b0, slot_render_y[ray_tag_out], 6'b0} + {8'b0, slot_render_x[ray_tag_out]});
                            pipe_in_shadow <= 1'b0;
                            pipe_ao <= (slot_mat_id[ray_tag_out] == 3'd1 || slot_mat_id[ray_tag_out] == 3'd2 || slot_mat_id[ray_tag_out] == 3'd3) ? 9'd256 : (sdf_dist <= 16'sh0000) ? 9'd128 : (sdf_dist >= 16'sh0080) ? 9'd256 : (9'd128 + {2'b0, sdf_dist[6:0]});
                            slot_active[ray_tag_out] <= 1'b0;
                        end else begin
                            slot_ao[ray_tag_out] <= (slot_mat_id[ray_tag_out] == 3'd1 || slot_mat_id[ray_tag_out] == 3'd2 || slot_mat_id[ray_tag_out] == 3'd3) ? 9'd256 : (sdf_dist <= 16'sh0000) ? 9'd128 : (sdf_dist >= 16'sh0080) ? 9'd256 : (9'd128 + {2'b0, sdf_dist[6:0]});
                            slot_state[ray_tag_out]    <= S_SHADOW;
                        end
                        pipe_mat_id <= slot_mat_id[ray_tag_out];
                        pipe_wave_blend <= slot_wave_blend[ray_tag_out];
                        pipe_ray_t <= slot_ray_t[ray_tag_out];
                        pipe_ray_dir_x <= slot_ray_dx[ray_tag_out];
                        pipe_ray_dir_y <= slot_ray_dy[ray_tag_out];
                        pipe_ray_dir_z <= slot_ray_dz[ray_tag_out];
                        pipe_steps <= slot_step_cnt[ray_tag_out];
                        pipe_hit_x       <= slot_hit_x[ray_tag_out];
                        pipe_hit_z       <= slot_hit_z[ray_tag_out];
                        pipe_underwater  <= slot_underwater[ray_tag_out];
                        pipe_water_depth <= slot_underwater[ray_tag_out] ? uw_depth_comb : 8'd0;
                        pipe_water_gx    <= slot_water_gx[ray_tag_out];
                        pipe_water_gz    <= slot_water_gz[ray_tag_out];
                        pipe_water_wx    <= slot_water_wx[ray_tag_out];
                        pipe_water_wz    <= slot_water_wz[ray_tag_out];
                        pipe_water_foam <= slot_underwater[ray_tag_out] ? slot_water_foam[ray_tag_out] : 2'd0;

                        //slot_active[ray_tag_out] <= 1'b0;
                    end
                    S_SHADOW: begin
                        // Note: sdf_dist is Q6.10, slot_sh_t is Q8.8
                        if (sdf_dist < 16'sh0008 && slot_sh_steps[ray_tag_out] > 4'd0) begin
                            // Retire immediately with shadow
                            pipe_we <= 1'b1;
                            pipe_hit <= 1'b1;
                            pipe_addr <= ({1'b0, slot_render_y[ray_tag_out], 8'b0} + {3'b0, slot_render_y[ray_tag_out], 6'b0} + {8'b0, slot_render_x[ray_tag_out]});
                            pipe_ao <= slot_ao[ray_tag_out];
                            pipe_in_shadow <= 1'b1;
                            pipe_mat_id <= slot_mat_id[ray_tag_out];
                            pipe_wave_blend <= slot_wave_blend[ray_tag_out];
                            pipe_ray_t <= slot_ray_t[ray_tag_out];
                            pipe_ray_dir_x <= slot_ray_dx[ray_tag_out];
                            pipe_ray_dir_y <= slot_ray_dy[ray_tag_out];
                            pipe_ray_dir_z <= slot_ray_dz[ray_tag_out];
                            pipe_steps <= slot_step_cnt[ray_tag_out];
                            pipe_hit_x     <= slot_hit_x[ray_tag_out];
                            pipe_hit_z     <= slot_hit_z[ray_tag_out];
                            pipe_underwater  <= slot_underwater[ray_tag_out];
                            pipe_water_depth <= slot_underwater[ray_tag_out] ? uw_depth_comb : 8'd0;
                            pipe_water_gx    <= slot_water_gx[ray_tag_out];
                            pipe_water_gz    <= slot_water_gz[ray_tag_out];
                            pipe_water_wx    <= slot_water_wx[ray_tag_out];
                            pipe_water_wz    <= slot_water_wz[ray_tag_out];
                            pipe_water_foam <= slot_underwater[ray_tag_out] ? slot_water_foam[ray_tag_out] : 2'd0;

                            slot_active[ray_tag_out] <= 1'b0;
                        end else if (slot_sh_steps[ray_tag_out] >= 4'd12 || slot_sh_t[ray_tag_out] >= 16'sh0300) begin // Clear / Max Steps
                            // Retire immediately with no shadow
                            pipe_we <= 1'b1;
                            pipe_hit <= 1'b1;
                            pipe_addr <= ({1'b0, slot_render_y[ray_tag_out], 8'b0} + {3'b0, slot_render_y[ray_tag_out], 6'b0} + {8'b0, slot_render_x[ray_tag_out]});
                            pipe_ao <= slot_ao[ray_tag_out];
                            pipe_in_shadow <= 1'b0;
                            pipe_mat_id <= slot_mat_id[ray_tag_out];
                            pipe_wave_blend <= slot_wave_blend[ray_tag_out];
                            pipe_ray_t <= slot_ray_t[ray_tag_out];
                            pipe_ray_dir_x <= slot_ray_dx[ray_tag_out];
                            pipe_ray_dir_y <= slot_ray_dy[ray_tag_out];
                            pipe_ray_dir_z <= slot_ray_dz[ray_tag_out];
                            pipe_steps <= slot_step_cnt[ray_tag_out];
                            pipe_hit_x     <= slot_hit_x[ray_tag_out];
                            pipe_hit_z     <= slot_hit_z[ray_tag_out];
                            pipe_underwater  <= slot_underwater[ray_tag_out];
                            pipe_water_depth <= slot_underwater[ray_tag_out] ? uw_depth_comb : 8'd0;
                            pipe_water_gx    <= slot_water_gx[ray_tag_out];
                            pipe_water_gz    <= slot_water_gz[ray_tag_out];
                            pipe_water_wx    <= slot_water_wx[ray_tag_out];
                            pipe_water_wz    <= slot_water_wz[ray_tag_out];
                            pipe_water_foam <= slot_underwater[ray_tag_out] ? slot_water_foam[ray_tag_out] : 2'd0;

                            slot_active[ray_tag_out] <= 1'b0;
                        end else begin
                            logic sh_fast;
                            sh_fast = (sdf_dist > 16'sh0100);
                            slot_sh_t[ray_tag_out]     <= slot_sh_t[ray_tag_out] + (sh_fast ? 16'sh0080 : 16'sh0020);
                            slot_sh_px[ray_tag_out]    <= sat16(32'(slot_sh_px[ray_tag_out]) + (sh_fast ? (32'(light_dir_x) >>> 1) : (32'(light_dir_x) >>> 3)));
                            slot_sh_py[ray_tag_out]    <= sat16(32'(slot_sh_py[ray_tag_out]) + (sh_fast ? (32'(light_dir_y) >>> 1) : (32'(light_dir_y) >>> 3)));
                            slot_sh_pz[ray_tag_out]    <= sat16(32'(slot_sh_pz[ray_tag_out]) + (sh_fast ? (32'(light_dir_z) >>> 1) : (32'(light_dir_z) >>> 3)));
                            slot_sh_steps[ray_tag_out] <= slot_sh_steps[ray_tag_out] + 4'd1;
                        end
                    end
                    default: begin
                        slot_state[ray_tag_out] <= S_MARCH;
                    end
                endcase
            end

            // Unconditionally forward slot normal to remove CEA2 clock-enable routing into shader DSPs
            pipe_norm_x <= slot_norm_x[ray_tag_out];
            pipe_norm_y <= slot_norm_y[ray_tag_out];
            pipe_norm_z <= slot_norm_z[ray_tag_out];

            // Normalizer Return Check
            if (norm_out_valid) begin
                slot_norm_x[norm_tag_out] <= norm_out_x;
                slot_norm_y[norm_tag_out] <= norm_out_y;
                slot_norm_z[norm_tag_out] <= norm_out_z;

                slot_state[norm_tag_out] <= S_AO;
            end
        end
    end

    // Distance Calculation Instantiation
    sdf_scene sdf_scene_inst (
        .clk(clk),
        .reset(reset),
        .pos_x_in(sdf_pos_x),
        .pos_y_in(sdf_pos_y),
        .pos_z_in(sdf_pos_z),
        .pos_x_out(sdf_pos_x_out),
        .pos_y_out(sdf_pos_y_out),
        .pos_z_out(sdf_pos_z_out),
        .is_ground_hit(is_ground_hit),
        .carve_en(carve_en),
        .carve_x(carve_x),
        .carve_y(carve_y),
        .carve_z(carve_z),
        .carve_radius(carve_radius),
        .surface_mode(surface_mode),
        .tool_shape(tool_shape),
        .anim_phase(anim_phase),
        .wave_phase(wave_phase),
        .crest_h0(crest_h0),
        .crest_h1(crest_h1),
        .crest_h2(crest_h2),
        .wave_ext(wave_ext),
        .wave_ext_id(wave_ext_id),
        .ramp_x(ramp_x),
        .ramp_z(ramp_z),
        .ramp_h(ramp_h),
        .ramp_dir(ramp_dir),
        .arc_x(arc_x),
        .arc_z(arc_z),
        .arc_depth(arc_depth),
        .arc_dir(arc_dir),
        .water_radius(water_radius),
        .char_x(char_x),
        .char_y(char_y),
        .char_z(char_z),
        .char_yaw(char_yaw),
        .mon_rise(mon_rise),
        .mon_wet(mon_wet),
        .p_carve_en(p_carve_en),
        .p_carve_x(p_carve_x),
        .p_carve_y(p_carve_y),
        .p_carve_z(p_carve_z),
        .bin_bram_addr(bin_bram_addr),
        .bin_bram_dout(bin_bram_dout),
        .prim_wr_en(prim_wr_en),
        .prim_wr_addr(prim_wr_addr),
        .prim_wr_data(prim_wr_data),
        .in_valid(sdf_in_valid),
        .dist_out(sdf_dist),
        .grad_x_out(sdf_grad_x),
        .grad_y_out(sdf_grad_y),
        .grad_z_out(sdf_grad_z),
        .mat_id_out(sdf_mat_id_out),
        .wave_blend_out(sdf_wave_blend_out),
        .water_foam_out(sdf_water_foam_out),
        .out_valid(sdf_valid),
        .ray_tag_in(ray_tag_in),
        .ray_tag_out(ray_tag_out),
        .underwater_pass(slot_underwater[ray_tag_in]),
        .char_pitch(char_pitch),
        .char_roll(char_roll),
        .fish_x(fish_x),
        .fish_z(fish_z),
        .fish_yaw(fish_yaw),
        .orb_r(orb_r),
        .relic_en(relic_en),
        .relic_x(relic_x),
        .relic_y(relic_y),
        .relic_z(relic_z),
        .gates_cleared(gates_cleared)
    );

    // Normalizer Instantiation
    vec3_normalize vec3_normalize_inst (
        .clk(clk),
        .reset(reset),
        .nx_in(norm_in_x),
        .ny_in(norm_in_y),
        .nz_in(norm_in_z),
        .tag_in(norm_tag_in),
        .valid(norm_in_valid),
        .norm_x(norm_out_x),
        .norm_y(norm_out_y),
        .norm_z(norm_out_z),
        .tag_out(norm_tag_out),
        .out_valid(norm_out_valid)
    );


    //
    // Section 3
    // Shading and Framebuffer Writeback
    //

    logic pipe_we_r [1:9];
    logic pipe_hit_r [1:9];
    logic [2:0]  pipe_mat_id_r [1:9];
    logic [16:0] pipe_addr_r [1:9];
    logic [15:0] shaded_output;
    logic signed [15:0] pipe_ray_t_r [1:9];
    logic signed [15:0] pipe_ray_dir_x_r [1:9];
    logic signed [15:0] pipe_ray_dir_y_r [1:9];
    logic signed [15:0] pipe_ray_dir_z_r [1:9];

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            for (int i = 1; i <= 9; i++) begin
                pipe_we_r[i]   <= 1'b0;
                pipe_hit_r[i]  <= 1'b0;
                pipe_addr_r[i] <= 17'd0;
                pipe_mat_id_r[i] <= 3'd0;
                pipe_ray_t_r[i] <= 16'sh0000;
                pipe_ray_dir_x_r[i] <= 16'sh0000;
                pipe_ray_dir_y_r[i] <= 16'sh0000;
                pipe_ray_dir_z_r[i] <= 16'sh0100;
            end
            fb_we   <= 1'b0;
            fb_addr <= 17'd0;
            fb_din  <= 16'd0;
        end else begin
            pipe_we_r[1]   <= pipe_we;
            pipe_hit_r[1]  <= pipe_hit;
            pipe_addr_r[1] <= pipe_addr;
            pipe_mat_id_r[1] <= pipe_mat_id;
            pipe_ray_t_r[1] <= pipe_ray_t;
            pipe_ray_dir_x_r[1] <= pipe_ray_dir_x;
            pipe_ray_dir_y_r[1] <= pipe_ray_dir_y;
            pipe_ray_dir_z_r[1] <= pipe_ray_dir_z;

            for (int i = 2; i <= 9; i++) begin
                pipe_we_r[i]   <= pipe_we_r[i-1];
                pipe_hit_r[i]  <= pipe_hit_r[i-1];
                pipe_addr_r[i] <= pipe_addr_r[i-1];
                pipe_mat_id_r[i] <= pipe_mat_id_r[i-1];
                pipe_ray_t_r[i] <= pipe_ray_t_r[i-1];
                pipe_ray_dir_x_r[i] <= pipe_ray_dir_x_r[i-1];
                pipe_ray_dir_y_r[i] <= pipe_ray_dir_y_r[i-1];
                pipe_ray_dir_z_r[i] <= pipe_ray_dir_z_r[i-1];
            end

            fb_we   <= pipe_we_r[9];
            fb_addr <= pipe_addr_r[9];
            fb_din  <= shaded_output; // Sky Blue for Misses
        end
    end

    sphere_shader sphere_shader_inst (
        .clk(clk),
        .reset(reset),
        .hit(pipe_hit),
        .mat_id(pipe_mat_id),
        .wave_blend(pipe_wave_blend),
        .anim_phase(anim_phase),
        .ray_t(pipe_ray_t),
        .ray_dir_x(pipe_ray_dir_x),
        .ray_dir_y(pipe_ray_dir_y),
        .ray_dir_z(pipe_ray_dir_z),
        .norm_x(pipe_norm_x),
        .norm_y(pipe_norm_y),
        .norm_z(pipe_norm_z),
        .light_dir_x(light_dir_x),
        .light_dir_y(light_dir_y),
        .light_dir_z(light_dir_z),
        .half_x(half_x),
        .half_y(half_y),
        .half_z(half_z),
        .hit_x(pipe_hit_x),
        .hit_z(pipe_hit_z),
        .char_x(char_x),
        .char_z(char_z),
        .char_sin_yaw(char_sin_yaw),
        .char_cos_yaw(char_cos_yaw),
        .char_speed(char_speed),
        .land_x(land_x),
        .land_z(land_z),
        .shockwave_r(shockwave_r),
        .sphere_material(sphere_material),
        .debug_view_mode(debug_view_mode),
        .steps(pipe_steps[6:0]),
        .shaded_output(shaded_output),
        .ao_in(pipe_ao),
        .in_shadow(pipe_in_shadow),
        .in_underwater(pipe_underwater),
        .water_depth(pipe_water_depth),
        .water_gx(pipe_water_gx),
        .water_gz(pipe_water_gz),
        .water_foam(pipe_water_foam)
    );

endmodule
