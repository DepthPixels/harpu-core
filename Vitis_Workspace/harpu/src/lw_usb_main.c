#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include "platform.h"
#include "lw_usb/GenericMacros.h"
#include "lw_usb/GenericTypeDefs.h"
#include "lw_usb/MAX3421E.h"
#include "lw_usb/USB.h"
#include "lw_usb/usb_ch9.h"
#include "lw_usb/transfer.h"
#include "lw_usb/HID.h"

#include "xparameters.h"
#include <xgpio.h>

extern HID_DEVICE hid_device;

// Quarter-wave Q8.8 sine/cosine lookup table
static const int16_t SIN_QTR[65] = {
    0, 6, 13, 19, 25, 31, 38, 44, 50, 56, 62, 68, 74, 80, 86, 92,
    98, 104, 109, 115, 121, 126, 132, 137, 142, 147, 152, 157, 162, 167, 172, 177,
    181, 185, 190, 194, 198, 202, 206, 209, 213, 216, 220, 223, 226, 229, 231, 234,
    237, 239, 241, 243, 245, 247, 248, 250, 251, 252, 253, 254, 255, 255, 256, 256, 256
};
static int16_t lut_sin(uint8_t a) {
    uint8_t q = a >> 6, i = a & 63;
    if (q == 0) return SIN_QTR[i];
    if (q == 1) return SIN_QTR[64 - i];
    if (q == 2) return -SIN_QTR[i];
    return -SIN_QTR[64 - i];
}
static int16_t lut_cos(uint8_t a) { return lut_sin((uint8_t)(a + 64)); }

// Trochoidal Swell Configuration (Q8.8) — must match sdf_scene.sv
#define TROCH_K_DUNE1 24
#define TROCH_K_DUNE2 16
#define TROCH_K_SWELL1 56
#define TROCH_K_SWELL2 40

static int16_t troch(int16_t s, int16_t c, int k) {
    return (int16_t)(s + (((((int32_t)s * c) >> 13) * k) >> 2));
}

static XGpio Gpio_hex;
static XGpio prim_data_gpio;
static XGpio prim_ctrl_gpio;
static XGpio phys_gpio;
static volatile u32 *bin_ram = (volatile u32 *)XPAR_AXI_BRAM_CTRL_BIN_S_AXI_BASEADDR;
static u8 next_prim_id;
static u8 wr_strobe;
static u8 phys_strobe;
static u8 prev_r2_down;
static u8 prev_l2_down;
static u8 prev_circle;
static u8 prev_dpad_up;
static u8 prev_dpad_down;
static u8 prev_dpad_left;
static u8 prev_dpad_right;
static u8 ramp_persist;
static u8 prev_cross;
static u8 anim_en = 1;
static u8 grounded = 0;
static s16 char_vy_fp = 0;
static u16 air_ticks = 0;
static s16 roll_smooth = 0;
static s16 char_yaw_fp = 0;
static s16 cam_yaw_fp = 0;
static s32 cam_pitch_fp = 0;  // 10-bit fixed point: upper 8 bits for pitch, lower 2 bits for fraction
static s32 cam_roll_fp = 0;   // 10-bit fixed point: upper 8 bits for roll, lower 2 bits for fraction
static s32 cam_y_fp = 64 << 4;
static u16 cam_idle_ticks = 0;
static u8 anim_div = 0;
static u8 cam_recenter;
static u8 prev_r3;

// Physics State
static s32 char_x = 0, char_y = 0, char_z = -7168;  // Character position (Q8.8 fixed point)
static s16 char_yaw;                 // Character yaw (Q8.8 fixed point)
static s16 char_speed;          // Character speed (Q8.8 fixed point)
static s32 origin_x, origin_y, origin_z;  // Camera origin (Q8.8 fixed point)
static s16 cam_yaw, cam_pitch, cam_roll;  // Camera angles (Q8.8 fixed point)
static s8 char_pitch = 0, char_roll = 0;  // Surface-aligned board tilt (signed 8-bit)
static u16 fov_scale;               // Field of view scale
static u8 mon_rise, mon_wet;             // Monitor parameters
static s32 land_x, land_z;        // Landing position (Q8.8 fixed point)
static u16 shockwave_r = 0, water_radius = 0x0500; // Shockwave and water radius
static u16 anim_phase;                // Animation phase
static u32 flags;                          // Flags
static u8 gates_cleared;             // Gates cleared
static u8 debug_view_mode;              // Debug view mode
static u8 orb_r = 96;
static u8 relic_en = 1;
static u8 relic_unlocked = 0;
static u8 relic_homing = 0;
static u8 arc_active = 0;
static u8 z1_state = 0;
static u8 slow_mo_ticks = 0;
static u16 water_target = 0x0500;
static s32 relic_x = 0, relic_y = 0x0240, relic_z = 0x1C00;
static u8 last_on_feature = 0;
static u8 wave_surf_active = 0;
static s8 wave_surf_sx = 0, wave_surf_sz = 0;
static s16 wave_surf_s32 = 0;
static s16 wave_surf_l32 = 0;
static s16 wave_surf_t0 = 256, wave_surf_t1 = 512;
static u8 wave_ext = 0;
static u8 wave_ext_id = 3;
static u8 wave_ext_fp = 0;
static u8 wave_ext_hold = 0;
static u8 wave_surf_id = 3;
static s32 ramp_x = 0, ramp_z = 0;
static u8 ramp_h = 0, ramp_dir = 2;
static s32 arc_x = 0, arc_z = 0;
static u8 arc_depth = 0;
static u8 arc_dir = 2;
static uint8_t air_move_yaw = 0;
static u8 flow_combo = 0;
static u16 flow_pts = 0;
static u8 flow_bar_tx = 0;
static u8 flow_status_tx = 0;
static u8 flow_status_ticks = 0;
static u16 air_spin_accum = 0;
static u8 wipeout_ticks = 0;
static u8 prev_options = 0;
static u8 score_up_ev = 0, score_dn_ev = 0;
static u8 score_sfx_cd = 0;
static u16 score_pts_ref = 0;
static u8 score_combo_ref = 0;

static const u16 FLOW_CAP[6] = {100, 100, 160, 240, 340, 460};
static void add_flow_pts(u16 pts) {
	if (flow_combo == 0) {
		flow_combo = 1;
		flow_pts = pts;
	} else {
		flow_pts += pts;
	}
	while (flow_combo < 5 && flow_pts >= FLOW_CAP[flow_combo]) {
		flow_pts -= FLOW_CAP[flow_combo];
		flow_combo++;
		flow_pts += (FLOW_CAP[flow_combo] >> 2);
	}
	if (flow_pts > FLOW_CAP[flow_combo]) flow_pts = FLOW_CAP[flow_combo];
}
static u8 prompt_id = 0;
static u8 slingshot_ticks = 0;
static u8 drift_hint_ticks = 0;
static u8 boost_bar_tx = 63;
static u8 ability_bits_tx = 0;
static u16 arc_hold_ticks = 0;
static u8 stunt_combo = 0;
static s16 air_pitch_bias = 0;
static s32 fish_x = 0, fish_z = 9216;
static s16 last_fall_vy = 0;
static u8 fish_yaw = 0;
static u32 fish_lfsr = 0xACE1u;
static u8 fish_wander = 0;
static s16 fish_off_r = 640;
static u8 fish_retime = 24;
static u8 fish_wdiv = 3;
static s16 fish_svx = 0, fish_svy = 0;

static u16 wave_phase = 0;
static u8 crest_h[3] = {0, 3, 6};
static u8 lfsr = 0xAC;
static u8 wp_prev[3] = {0xFF, 0xFF, 0xFF};
static u8 crest_upd[3] = {0, 0, 0};
static u8 anim_prev2 = 0;
static u8 slow_div_tog = 0;
static u8 anim_slow2 = 0;

static u8 lfsr_step(void) {
    u8 fb = (u8)(((lfsr >> 7) ^ (lfsr >> 5) ^ (lfsr >> 4) ^ (lfsr >> 3)) & 1);
    lfsr = (u8)((lfsr << 1) | fb);
    return lfsr;
}

static void phys_write_reg(u8 addr, u32 data) {
    XGpio_DiscreteWrite(&phys_gpio, 2, data);
    phys_strobe ^= 1;
    XGpio_DiscreteWrite(&phys_gpio, 1, ((u32)phys_strobe << 4) | (addr & 0xF));
}

static void phys_send_frame() {
    u8 spd_tx = (char_speed < 0) ? 0 : (char_speed > 255) ? 255 : (u8)char_speed;
    phys_write_reg(0, ((u32)(u16)char_x << 16) | (u16)char_z);
    phys_write_reg(1, ((u32)(u16)char_y << 16) | ((u32)(u8)char_yaw << 8) | spd_tx);
    phys_write_reg(2, ((u32)(u16)origin_x << 16) | (u16)origin_z);
    phys_write_reg(3, ((u32)(u16)origin_y << 16) | ((u32)(u8)cam_yaw << 8) | (u8)cam_pitch);
    phys_write_reg(4, ((u32)(u8)cam_roll << 24) | ((u32)(u8)fov_scale << 16) | ((u32)mon_rise << 8) | mon_wet);
    phys_write_reg(5, ((u32)(u16)land_x << 16) | (u16)land_z);
    phys_write_reg(6, ((u32)shockwave_r << 16) | water_radius);
    u32 flags_tx = (flags & 0x00FB) | ((u32)(relic_en & 1) << 2) | ((u32)orb_r << 8);
    phys_write_reg(7, ((u32)(flags_tx & 0xFFFF) << 16) | ((u32)(gates_cleared & 0xF) << 10) | ((u32)(debug_view_mode & 0x3) << 8) | (u8)anim_phase);
    // Write 10-bit fixed point values for char_pitch and char_roll
    phys_write_reg(8, ((u32)((fish_yaw >> 4) & 0xF) << 28) | (((u32)(cam_yaw_fp & 0xF)) << 24) | (((u32)(cam_roll_fp & 0xF)) << 20) | (((u32)(cam_pitch_fp & 3)) << 18) | (((u32)(u8)char_pitch) << 8) | (u8)char_roll);
    phys_write_reg(9, ((u32)(u16)fish_x << 16) | (u16)fish_z);
    phys_write_reg(10, ((u32)(u16)relic_x << 16) | (u16)relic_z);
    phys_write_reg(11, (u32)(u16)relic_y | ((u32)(flow_bar_tx & 0x3F) << 16));
    phys_write_reg(12, (u32)wave_phase | ((u32)(crest_h[0] & 7) << 9) | ((u32)(crest_h[1] & 7) << 12) | ((u32)(crest_h[2] & 7) << 15) | ((u32)(wave_ext & 0xF) << 18) | ((u32)(wave_ext_id & 3) << 22) | ((u32)(arc_dir & 7) << 24) | ((u32)(flow_combo & 7) << 27) | ((u32)(flow_status_tx & 3) << 30));
    phys_write_reg(13, ((u32)(u16)ramp_x << 16) | (u16)ramp_z);
    phys_write_reg(14, (u32)ramp_h | ((u32)(ramp_dir & 7) << 8) | ((u32)arc_depth << 11) | ((u32)(prompt_id & 7) << 19) | ((u32)(boost_bar_tx & 0x3F) << 22) | ((u32)(ability_bits_tx & 0xF) << 28));
    phys_write_reg(15, ((u32)(u16)arc_x << 16) | (u16)arc_z);
}

static uint8_t dir_to_yaw(int32_t dx, int32_t dz) {
    int32_t ax = (dx < 0) ? -dx : dx;
    int32_t az = (dz < 0) ? -dz : dz;
    uint8_t a;
    if (ax == 0 && az == 0) return 0;
    if (az >= ax) a = (uint8_t)((ax * 32) / az);
    else          a = (uint8_t)(64 - ((az * 32) / ax));
    if (dx >= 0 && dz >= 0) return a;
    if (dx >= 0 && dz <  0) return (uint8_t)(128 - a);
    if (dx <  0 && dz <  0) return (uint8_t)(128 + a);
    return (uint8_t)(256 - a);
}

static u8 yaw_to_dir8(uint8_t y) {
    uint8_t oct = (uint8_t)(((uint16_t)y + 16) >> 5) & 7;
    static const u8 map[8] = {2, 4, 0, 5, 3, 7, 1, 6};
    return map[oct];
}

static void aabb_push(s32 cx, s32 cz, s32 hx, s32 hz) {
    s32 dx = char_x - cx, dz = char_z - cz;
    s32 ax = (dx < 0) ? -dx : dx, az = (dz < 0) ? -dz : dz;
    if (ax < hx && az < hz) {
        if ((hz - az) <= (hx - ax)) char_z = (dz < 0) ? (cz - hz) : (cz + hz);
        else char_x = (dx < 0) ? (cx - hx) : (cx + hx);
    }
}

__attribute__((optimize("Os"))) static int16_t eval_ground_y(int16_t x, int16_t z, uint8_t anim_phase, int16_t water_radius, uint16_t wave_phase, uint8_t h0, uint8_t h1, uint8_t h2, uint8_t anim_slow2, int16_t *out_gx, int16_t *out_gz) {
    int16_t ax = (x < 0) ? -x : x;
    int16_t wz = z - 9216;
    int16_t az = (wz < 0) ? -wz : wz;
    int16_t mx = (ax > az) ? ax : az;
    int16_t mn = (ax < az) ? ax : az;
    int16_t world_r = mx + (mn >> 1);
    int16_t depth = water_radius - world_r;
    int16_t z_margin = z - 5632;
    if (z_margin < depth) depth = z_margin;
    int16_t wave_blend = (depth <= 0) ? 0 : (depth >= 512) ? 255 : (depth >> 1);

    uint8_t theta1   = (uint8_t)((x >> 3) + (z >> 4));
    uint8_t theta2   = (uint8_t)((z >> 2) - (x >> 2) - anim_phase);
    uint8_t theta_d2 = (uint8_t)((z >> 4) - (x >> 3));
    uint8_t theta3   = (uint8_t)((x >> 2) + (z >> 2) + anim_slow2);

    int16_t s1  = lut_sin(theta1);
    int16_t s2  = lut_sin(theta2);
    int16_t sd2 = lut_sin(theta_d2);
    int16_t s3  = lut_sin(theta3);
    int16_t c1  = lut_cos(theta1);
    int16_t cd2 = lut_cos(theta_d2);
    int16_t c2  = lut_cos(theta2);
    int16_t c3  = lut_cos(theta3);

    int16_t d1 = troch(s1, c1, TROCH_K_DUNE1);
    int16_t d2 = troch(sd2, cd2, TROCH_K_DUNE2);
    int16_t s2t = troch(s2, c2, TROCH_K_SWELL1);
    int16_t s3t = troch(s3, c3, TROCH_K_SWELL2);
    uint8_t xp = (uint8_t)((x >> 3) & 0xFF);
    uint8_t xt = (xp & 0x80) ? (uint8_t)(~xp & 0x7F) : (uint8_t)(xp & 0x7F);
    int16_t zw = (int16_t)(z - 4096 + ((int16_t)xt - 64));
    int16_t azw = (zw < 0) ? -zw : zw;
    int16_t u = (zw < 0) ? ((azw >= 2048) ? 256 : (int16_t)(azw >> 3))
                         : ((azw >= 1536) ? 256 : (int16_t)((azw >> 3) + (azw >> 5) + (azw >> 7)));
		if (ax > 8448)
		{
			int16_t ax_ov = ax - 8448;
			u += (ax_ov >= 512) ? 256 : (int16_t)(ax_ov >> 1);
		}
		if (u > 256) u = 256;
    int16_t u2 = (int16_t)(((int32_t)u * u) >> 8);
    int16_t bell = 256 - u2;
    int16_t b2 = (int16_t)(((int32_t)bell * bell) >> 8);
    int16_t dh = 0, gz_raw = 0;
    if (b2 > 0 && ax < 8960) {
        dh = (b2 << 2);
        int16_t ub = (int16_t)(((int32_t)u * bell) >> 8);
        gz_raw = (zw < 0) ? (ub + (ub >> 1)) : -(ub << 1);
    }
    int16_t sw_h = 0, sw_gz = 0;
    if (z < 4352) {
        int16_t sw_z = (int16_t)(z + 2048 + ((int16_t)xt - 64));
        int16_t sw_az = (sw_z < 0) ? -sw_z : sw_z;
        int16_t sw_u_raw = (sw_az >= 1536) ? 256 : (int16_t)((sw_az >> 3) + (sw_az >> 5) + (sw_az >> 7));
        int16_t sw_tx = (ax <= 5120) ? 256 : (ax >= 7168) ? 0 : (int16_t)(256 - ((ax - 5120) >> 3));
        int16_t sw_u = sw_u_raw + (256 - sw_tx);
        if (sw_u > 256) sw_u = 256;
        int16_t sw_u2 = (int16_t)(((int32_t)sw_u * sw_u) >> 8);
        int16_t sw_bell = 256 - sw_u2;
        int16_t sw_b2 = (int16_t)(((int32_t)sw_bell * sw_bell) >> 8);
        if (sw_b2 > 0) {
            sw_h = sw_b2 + (sw_b2 >> 1) + (sw_b2 >> 2);
            int16_t sw_ub = (int16_t)(((int32_t)sw_u * sw_bell) >> 9);
            sw_gz = (sw_z < 0) ? sw_ub : -sw_ub;
        }
    }
    int16_t wall_h = 0, wall_gx = 0, wall_gz = 0;
    int16_t ax_r = (ax > 8704) ? (ax - 8704) : (8704 - ax);
    int16_t ew_h = (ax_r < 768 && z < 4864 && z > -10496) ? (1536 - (ax_r << 1)) : 0;
    if (z >= 4352 && z < 4864) {
        int16_t nt = (4864 - z) << 1;
        if (nt < ew_h) ew_h = nt;
    }
    if (z > -10496 && z < -9728) {
        int16_t st = (z + 10496) << 1;
        if (st < ew_h) ew_h = st;
    }
    int16_t ew_gx = (ew_h > 0) ? ((ax < 8704) ? ((x < 0) ? -512 : 512) : ((x < 0) ? 512 : -512)) : 0;
    int16_t az_r = (z + 9728 < 0) ? -(z + 9728) : (z + 9728);
    int16_t s_h  = (az_r < 768 && ax < 9472) ? (1536 - (az_r << 1)) : 0;
    int16_t s_gz = (s_h > 0) ? ((z > -9728) ? -512 : 512) : 0;
    if (s_h > ew_h) {
        wall_h = s_h;
        wall_gx = 0;
        wall_gz = s_gz;
    } else {
        wall_h = ew_h;
        wall_gx = ew_gx;
    }
    int16_t rh_add = 0, r_gx = 0, r_gz = 0, a_carve = 0, a_gx = 0, a_gz = 0;
    if (ramp_h != 0) {
        int16_t rsx = 0, rsz = 0;
        if (ramp_dir == 0 || ramp_dir == 4 || ramp_dir == 5) rsx = 1;
        else if (ramp_dir == 1 || ramp_dir == 6 || ramp_dir == 7) rsx = -1;
        if (ramp_dir == 2 || ramp_dir == 4 || ramp_dir == 6) rsz = 1;
        else if (ramp_dir == 3 || ramp_dir == 5 || ramp_dir == 7) rsz = -1;
        int32_t rdx = (int32_t)x - ramp_x;
        int32_t rdz = (int32_t)z - ramp_z;
        int32_t r_al = (int32_t)rsx * rdx + (int32_t)rsz * rdz;
        int32_t r_lt = (int32_t)(-rsz) * rdx + (int32_t)rsx * rdz;
        if (r_lt < 0) r_lt = -r_lt;
        if (rsx != 0 && rsz != 0) {
            r_al = (r_al >> 1) + (r_al >> 2) - (r_al >> 6);
            r_lt = (r_lt >> 1) + (r_lt >> 2) - (r_lt >> 6);
        }
        int32_t pa = (r_al <= -512 || r_al >= 128) ? 0 : ((r_al <= 0) ? ((r_al + 512) >> 1) : (256 - (r_al << 1)));
        int32_t pl = (r_lt >= 352) ? 0 : ((r_lt <= 224) ? 256 : (256 - ((r_lt - 224) << 1)));
        int32_t rb = (pa * pl) >> 8;
        if (rb > 0) {
            rh_add = (int16_t)(((ramp_h & 0x80) ? (rb >> 1) : 0)
                             + ((ramp_h & 0x40) ? (rb >> 2) : 0)
                             + ((ramp_h & 0x20) ? (rb >> 3) : 0)
                             + ((ramp_h & 0x10) ? (rb >> 4) : 0));
            int32_t rg_mag = (int32_t)(ramp_h >> 1);
            int32_t r_sg = (r_al < 0) ? (rg_mag >> 1) : -rg_mag;
            if (rsx > 0) r_gx = (int16_t)r_sg; else if (rsx < 0) r_gx = (int16_t)(-r_sg);
            if (rsz > 0) r_gz = (int16_t)r_sg; else if (rsz < 0) r_gz = (int16_t)(-r_sg);
        }
    }
    if (arc_depth != 0) {
        int16_t asx = 0, asz = 0;
        if (arc_dir == 0 || arc_dir == 4 || arc_dir == 5) asx = 1;
        else if (arc_dir == 1 || arc_dir == 6 || arc_dir == 7) asx = -1;
        if (arc_dir == 2 || arc_dir == 4 || arc_dir == 6) asz = 1;
        else if (arc_dir == 3 || arc_dir == 5 || arc_dir == 7) asz = -1;
        int32_t adx = (int32_t)x - arc_x;
        int32_t adz = (int32_t)z - arc_z;
        int32_t a_al = (int32_t)asx * adx + (int32_t)asz * adz;
        int32_t a_lt = (int32_t)(-asz) * adx + (int32_t)asx * adz;
        if (a_lt < 0) a_lt = -a_lt;
        if (asx != 0 && asz != 0) {
            a_al = (a_al >> 1) + (a_al >> 2) - (a_al >> 6);
            a_lt = (a_lt >> 1) + (a_lt >> 2) - (a_lt >> 6);
        }
        int32_t a_ua = (a_al < 0) ? (((-a_al) >= 384) ? 256 : (((-a_al) >> 1) + ((-a_al) >> 3) + ((-a_al) >> 4)))
                                  : ((a_al >= 1536) ? 256 : ((a_al >> 3) + (a_al >> 5) + (a_al >> 6)));
        int32_t a_ul = (a_lt >= 384) ? 256 : ((a_lt >> 1) + (a_lt >> 3) + (a_lt >> 4));
        int32_t a_u = a_ua + a_ul;
        if (a_u < 256) {
            int32_t a_bell = 256 - ((a_u * a_u) >> 8);
            if (a_bell > 0) {
                int32_t a_base = a_bell + (a_bell >> 2);
                a_carve = (int16_t)(((arc_depth & 0x80) ? a_base : 0)
                                  + ((arc_depth & 0x40) ? (a_base >> 1) : 0)
                                  + ((arc_depth & 0x20) ? (a_base >> 2) : 0));
                if (a_al < 0) {
                    int32_t a_gmag = a_bell >> 1;
                    if (asx > 0) a_gx = (int16_t)(-a_gmag); else if (asx < 0) a_gx = (int16_t)a_gmag;
                    if (asz > 0) a_gz = (int16_t)(-a_gmag); else if (asz < 0) a_gz = (int16_t)a_gmag;
                }
            }
        }
    }
    int16_t crest_h_sum = 0;
    int16_t crest_gx_sum = 0;
    int16_t crest_gz_sum = 0;
    int16_t best_w_h = 0, best_w_s32 = 0, best_w_l32 = 0, best_w_t0 = 256, best_w_t1 = 512;
    int8_t  best_w_sx = 0, best_w_sz = 0;
    uint8_t best_w_id = 3;
    if (water_radius > 0x0600) {
        int16_t m_rad = (water_radius - 256) - world_r;
        int16_t m_z = z - 5888;
        int16_t edge_margin = (m_rad < m_z) ? m_rad : m_z;
        int32_t edge_off = (edge_margin <= 0) ? 256 : (edge_margin >= 1024) ? 0 : (256 - (edge_margin >> 2));
        if (edge_off < 256) {
            int32_t z_lake = (int32_t)z - 9216;
            uint8_t hks[3] = {h0, h1, h2};
            int16_t crest_off[3] = {0, 1365, 2730};
            for (int kk = 0; kk < 3; kk++) {
                uint8_t hk = (uint8_t)(hks[kk] & 7);
                int16_t sx = 0, sz = 0;
                if (hk == 0 || hk == 4 || hk == 5) sx = 1;
                else if (hk == 1 || hk == 6 || hk == 7) sx = -1;
                if (hk == 2 || hk == 4 || hk == 6) sz = 1;
                else if (hk == 3 || hk == 5 || hk == 7) sz = -1;
                int32_t praw = (int32_t)sx * x + (int32_t)sz * z;
                int32_t l32 = (int32_t)(-sz) * x + (int32_t)sx * z_lake + ((kk == 1) ? -1024 : ((kk == 2) ? 1024 : 0));
                int32_t p32;
                if (sx != 0 && sz != 0) {
                    p32 = (praw >> 1) + (praw >> 2);
                    l32 = (l32 >> 1) + (l32 >> 2);
                } else {
                    p32 = praw;
                }
                if (l32 < 0) l32 = -l32;
                int32_t s32 = p32 - ((int32_t)wave_phase << 3) + crest_off[kk];
                s32 = (s32 & 0x0FFF) - 2048;
                int32_t d32 = (s32 > 0) ? ((s32 >> 2) + (s32 >> 4)) : ((-s32) >> 2);
                if (d32 > 256) d32 = 256;
                int32_t ext_len = ((uint8_t)kk == wave_ext_id) ? (((int32_t)wave_ext) << 7) : 0;
                int32_t t0 = (water_radius >> 3) + ext_len;
                int32_t t1 = (water_radius >> 2) + ext_len;
                int32_t off_lat = (l32 <= t0) ? 0 : (l32 >= t1) ? 256 : (((l32 - t0) >> 3) + ((l32 - t0) >> 5) + ((l32 - t0) >> 6));
                int32_t crest_u = d32 + off_lat + edge_off;
                if (crest_u > 256) crest_u = 256;
                int32_t u2 = (crest_u * crest_u) >> 8;
                int32_t bell = 256 - u2;
                int32_t b2_k = (bell * bell) >> 8;
                int32_t h_k = b2_k << 1;
                int32_t off = (wave_phase + 512 - 171 * kk) & 511;
                int32_t g = (off < 64) ? (16 - ((off + 3) >> 2)) : (off < 128) ? ((off - 64) >> 2) : 16;
                int32_t scaled = (h_k >> 4) * g;
                int32_t prod = (crest_u * bell) >> 8;
                int32_t sg = (s32 < 0) ? prod : -prod;
                int32_t sg_scaled = (sg >> 4) * g;
                if (sz < 0) crest_gz_sum += (int16_t)(-sg_scaled);
                else if (sz > 0) crest_gz_sum += (int16_t)sg_scaled;
                if (sx < 0) crest_gx_sum += (int16_t)(-sg_scaled);
                else if (sx > 0) crest_gx_sum += (int16_t)sg_scaled;
                crest_h_sum += (int16_t)scaled;
                if ((int16_t)scaled > best_w_h) {
                    best_w_h   = (int16_t)scaled;
                    best_w_id  = (uint8_t)kk;
                    best_w_sx  = (int8_t)sx;
                    best_w_sz  = (int8_t)sz;
                    best_w_s32 = (int16_t)s32;
                    best_w_l32 = (int16_t)l32;
                    best_w_t0  = (int16_t)t0;
                    best_w_t1  = (int16_t)t1;
                }
            }
        }
    }
    if (out_gx != NULL) {
        last_on_feature  = (dh > 32 || sw_h > 32 || crest_h_sum > 20 || rh_add > 24) ? 1 : 0;
        wave_surf_active = (best_w_h > 20) ? 1 : 0;
        wave_surf_id = (best_w_h > 20) ? best_w_id : 3;
        wave_surf_sx     = best_w_sx;
        wave_surf_sz     = best_w_sz;
        wave_surf_s32    = best_w_s32;
        wave_surf_l32    = best_w_l32;
        wave_surf_t0     = best_w_t0;
        wave_surf_t1     = best_w_t1;
    }
    int16_t hp_h = 0, hp_gx = 0;
    {
        int16_t hp_dx = (x < -23552) ? (int16_t)(-23552 - x) : (int16_t)(x + 23552);
        int16_t hp_dz = (z < 9216) ? (int16_t)(9216 - z) : (int16_t)(z - 9216);
        if (hp_dx < 1536 && hp_dz < 2048) {
            int16_t hp_u = (hp_dx < 1024) ? (hp_dx >> 2) : 256;
            int16_t hp_u2 = (int16_t)(((int32_t)hp_u * hp_u) >> 8);
            int16_t hp_raw = (hp_dx < 1024) ? (hp_u2 << 1) : (1536 - hp_dx);
            int16_t hp_zcap = (hp_dz <= 1536) ? 512 : (2048 - hp_dz);
            int16_t hp_h1 = (hp_raw < hp_zcap) ? hp_raw : hp_zcap;
            if (hp_h1 > 128) {
                hp_h = hp_h1 - 128;
                hp_gx = (hp_dx < 1024) ? ((x < -23552) ? hp_u : -hp_u) : ((x < -23552) ? 256 : -256);
            }
        }
    }
    int16_t dune_add = dh + sw_h + wall_h + crest_h_sum + rh_add - a_carve + hp_h;
    int16_t dune_gz = gz_raw + sw_gz + wall_gz + crest_gz_sum + r_gz + a_gz;
    int16_t dune_gx = ((xp & 0x80) ? -((gz_raw + sw_gz) >> 3) : ((gz_raw + sw_gz) >> 3)) + wall_gx + crest_gx_sum + r_gx + a_gx + hp_gx;
    int16_t swell_sum = (s2t >> 1) + (s3t >> 1);
    int16_t wave_h = (int16_t)(((int32_t)swell_sum * (int32_t)wave_blend) >> 10);
    int16_t ground_y = -256 + (d1 >> 2) + (d2 >> 3) + wave_h + dune_add;

    int16_t c2s = (int16_t)(((int32_t)c2 * (int32_t)wave_blend) >> 8);
    int16_t c3s = (int16_t)(((int32_t)c3 * (int32_t)wave_blend) >> 8);
    if (out_gx) {
        *out_gx = (c1 >> 2) - (cd2 >> 3) - (c2s >> 2) + (c3s >> 3) + dune_gx;
    }
    if (out_gz) {
        *out_gz = (c1 >> 3) + (cd2 >> 3) + (c2s >> 1) + (c3s >> 4) + dune_gz;
    }
    return ground_y;
}

static u8 clamp15(int v) {
	if (v < 0) return 0;
	if (v > 15) return 15;
	return (u8)v;
}

static void write_prim(u8 id, u8 en, u8 op, u8 shape, u16 r, u16 x, u16 y, u16 z) {
	u32 lo = ((u32)y << 16) | (u32)z;
	u32 hi = ((u32)en << 31) | ((u32)op << 30) | ((u32)(shape & 3) << 28) | ((u32)(r & 0xFFF) << 16) | (u32)x;
	XGpio_DiscreteWrite(&prim_data_gpio, 1, lo);
	XGpio_DiscreteWrite(&prim_data_gpio, 2, hi);
	wr_strobe ^= 1;
	u32 ctrl = (wr_strobe << 6) | (id & 0x3F);
	XGpio_DiscreteWrite(&prim_ctrl_gpio, 1, ctrl);
}

static void spatial_bin_clear(void) {
	u32 i;
	u8 id;
	for (i = 0; i < 4096; i++) {
		bin_ram[i] = 0xFFFFFFFF;
	}
	for (id = 0; id < 64; id++) {
		write_prim(id, 0, 0, 0, 0, 0, 0, 0);
	}
	next_prim_id = 0;
}

static const s16 ruins_tbl[20][4] = {
	{-2400, -5200,  96, 2}, { 2400, -5200,  96, 2},
	{-4400, -3200, 112, 3}, { 4400, -3200, 112, 3},
	{-1800, -1200,  88, 2}, { 1800, -1200,  88, 2},
	{-5800,   400,  96, 2}, { 5800,   400,  96, 2},
	{-3200,  2200, 112, 3}, { 3200,  2200, 112, 3},
	{-6400, -4800,  96, 2}, { 6400, -4800,  96, 2},
	{-4200,  5400,  96, 2}, { 4200,  5400,  96, 2},
	{-6200,  8400, 112, 3}, { 6200,  8400, 112, 3},
	{-3600, 11800,  96, 2}, { 3600, 11800,  96, 2},
	{-10400, 10800, 112, 2}, {10400, 10800, 112, 2}
};

static void register_prim_bins(u8 id, u16 x, u16 y, u16 z, u16 r, u8 shape) {
	int sx = (int)(s16)x, sy = (int)(s16)y, sz = (int)(s16)z, sr = (int)r;
	int rx = (shape == 3) ? (sr << 1) : sr;
	int ry = (shape == 2) ? (sr << 2) : sr;
	int rz = (shape == 3) ? (sr >> 1) : sr;
	u8 bx0 = clamp15(((sx - rx) >> 11) + 8);
	u8 bx1 = clamp15(((sx + rx) >> 11) + 8);
	u8 by0 = clamp15(((sy - ry) >> 11) + 8);
	u8 by1 = clamp15(((sy + ry) >> 11) + 8);
	u8 bz0 = clamp15(((sz - rz) >> 11) + 8);
	u8 bz1 = clamp15(((sz + rz) >> 11) + 8);
	u32 by, bz, bx;
	for (by = by0; by <= by1; by++) {
		for (bz = bz0; bz <= bz1; bz++) {
			for (bx = bx0; bx <= bx1; bx++) {
				u32 addr = (by << 8) | (bz << 4) | bx;
				u32 w = bin_ram[addr];
				if (((w >> 24) & 0xFF) != id && ((w >> 16) & 0xFF) != id &&
				    ((w >> 8) & 0xFF) != id && (w & 0xFF) != id) {
					bin_ram[addr] = (w << 8) | (id & 0xFF);
				}
			}
		}
	}
}

static void init_world_prims(void) {
	u8 i;
	for (i = 0; i < 20; i++) {
		s16 x = ruins_tbl[i][0];
		s16 z = ruins_tbl[i][1];
		u16 r = (u16)ruins_tbl[i][2];
		u8 shp = (u8)ruins_tbl[i][3];
		s16 gy = eval_ground_y(x, z, 0, 0x5000, 0, 0, 0, 0, 0, NULL, NULL);
		s16 y = (shp == 2) ? (s16)(gy - 128) : (s16)(gy - 64);
		write_prim(i, 1, 0, shp, r, (u16)x, (u16)y, (u16)z);
		register_prim_bins(i, (u16)x, (u16)y, (u16)z, r, shp);
	}
	next_prim_id = 20;
}

BYTE GetDriverandReport() {
	BYTE i;
	BYTE device = 0xFF;
	DEV_RECORD* tpl_ptr;
	for (i = 1; i < USB_NUMDEVICES; i++) {
		tpl_ptr = GetDevtable(i);
		if (tpl_ptr->epinfo != NULL) {
			device = tpl_ptr->devclass;
		}
	}
	return device;
}

void printHex (u32 data, unsigned channel)
{
	XGpio_DiscreteWrite (&Gpio_hex, channel, data);
}

int main() {
    init_platform();
    XGpio_Initialize(&Gpio_hex, XPAR_GPIO_USB_KEYCODE_DEVICE_ID);
   	XGpio_SetDataDirection(&Gpio_hex, 1, 0x00000000); //configure hex display GPIO
   	XGpio_SetDataDirection(&Gpio_hex, 2, 0x00000000); //configure hex display GPIO
	XGpio_Initialize(&prim_data_gpio, XPAR_AXI_GPIO_PRIM_DATA_DEVICE_ID);
	XGpio_SetDataDirection(&prim_data_gpio, 1, 0x00000000);
	XGpio_SetDataDirection(&prim_data_gpio, 2, 0x00000000);
	XGpio_Initialize(&prim_ctrl_gpio, XPAR_AXI_GPIO_PRIM_CTRL_DEVICE_ID);
	XGpio_SetDataDirection(&prim_ctrl_gpio, 1, 0x00000000);
	XGpio_Initialize(&phys_gpio, XPAR_AXI_GPIO_PHYS_DEVICE_ID);
	XGpio_SetDataDirection(&phys_gpio, 1, 0x00000000);
	XGpio_SetDataDirection(&phys_gpio, 2, 0x00000000);
	spatial_bin_clear();
	init_world_prims();
	origin_x = char_x;
	origin_y = char_y + 320;
	origin_z = char_z - 640;
	phys_send_frame();

	BYTE rcode;
	GAMEPAD_REPORT gamepadbuf;

	BYTE runningdebugflag = 0;
	BYTE errorflag = 0;
	BYTE device;

	MAX3421E_init();
	USB_init();

	BOOL gamepad_strobe = 0;
	while (1) {
		MAX3421E_Task();
		USB_Task();
		if (GetUsbTaskState() == USB_STATE_RUNNING) {
			if (!runningdebugflag) {
				runningdebugflag = 1;
				device = GetDriverandReport();
			} else if (device == 4) {
				// Gamepad shi
				rcode = gamepadPoll(&gamepadbuf);
				if (rcode == hrNAK) {
					continue;
				} else if (rcode) {
					continue;
				}

				if (gamepad_strobe)
					gamepad_strobe = 0;
				else
					gamepad_strobe = 1;

				// Channel 1 has both stick axes
				u32 stick_data = (gamepadbuf.buf[1]) | (gamepadbuf.buf[2] << 8) | (gamepadbuf.buf[3] << 16) | (gamepadbuf.buf[4] << 24);

				// Channel 2 has Triggers + Buttons + Strobe
				u32 btn_data = (gamepadbuf.buf[5]) | (gamepadbuf.buf[6] << 8) | (gamepadbuf.buf[8] << 16) | (gamepadbuf.buf[9] << 24);
				btn_data |= (1 << 30);           // is_gamepad mode flag
				if (gamepad_strobe) btn_data |= (1 << 31);

				// Write both channels
				printHex(stick_data, 1);
				printHex(btn_data, 2);
				static u8 drift_ticks = 0;
				static u8 drift_charge = 0;
				static u8 mini_turbo_ticks = 0;
				static u16 attract_idle_ticks = 0;
				static s32 hover_squash_fp = 0;
				static s16 land_pitch_dip = 0;
				u8 circle = (gamepadbuf.buf[8] & 0x40) ? 1 : 0;
				if (circle && !prev_circle) {
					spatial_bin_clear();
					init_world_prims();
					char_x = 0; char_y = 0; char_z = -7168;
					water_radius = 0x0500; water_target = 0x0500;
					orb_r = 96; relic_en = 1; relic_unlocked = 0; relic_homing = 0; arc_active = 0; z1_state = 0; slow_mo_ticks = 0;
					relic_x = 0; relic_y = 0x0240; relic_z = 0x1C00;
					char_vy_fp = 0; air_ticks = 0;
					char_yaw = 0; char_yaw_fp = 0; char_speed = 0;
					cam_yaw = 0; cam_yaw_fp = 0; cam_pitch = 0; cam_pitch_fp = 0; cam_roll = 0; roll_smooth = 0;
					cam_y_fp = 64 << 4;
					cam_recenter = 0; cam_idle_ticks = 0;
					wave_ext = 0; wave_ext_id = 3; wave_ext_fp = 0; wave_ext_hold = 0; wave_surf_id = 3;
					fish_x = 0; fish_z = 9216; fish_yaw = 0; fish_lfsr = 0xACE1u; fish_wander = 0; fish_off_r = 640; fish_retime = 24; fish_wdiv = 3; fish_svx = 0; fish_svy = 0;
					drift_ticks = 0; drift_charge = 0; mini_turbo_ticks = 0; attract_idle_ticks = 0; hover_squash_fp = 0; land_pitch_dip = 0;
					ramp_x = 0; ramp_z = 0; ramp_h = 0; ramp_dir = 2; ramp_persist = 0; arc_x = 0; arc_z = 0; arc_depth = 0; prompt_id = 0; slingshot_ticks = 0; drift_hint_ticks = 0; boost_bar_tx = 63; ability_bits_tx = 0; arc_hold_ticks = 0; stunt_combo = 0; air_pitch_bias = 0; arc_dir = 2; air_move_yaw = 0; flow_combo = 0; flow_pts = 0; flow_bar_tx = 0; flow_status_tx = 0; flow_status_ticks = 0; air_spin_accum = 0; wipeout_ticks = 0; gates_cleared = 0;
				}
				prev_circle = circle;
				u8 options_btn = (gamepadbuf.buf[9] & 0x20) ? 1 : 0;
				if (options_btn && !prev_options) {
					spatial_bin_clear();
					init_world_prims();
					char_x = 0; char_y = 200; char_z = 7600;
					water_radius = 0x5000; water_target = 0x5000;
					orb_r = 0; relic_en = 0; relic_unlocked = 1; relic_homing = 0; arc_active = 0; z1_state = 4; slow_mo_ticks = 0;
					gates_cleared = 7;
					char_vy_fp = 0; air_ticks = 0; grounded = 0;
					char_yaw = 0; char_yaw_fp = 0; char_speed = 140;
					cam_yaw = 0; cam_yaw_fp = 0; cam_pitch = 0; cam_pitch_fp = 0; cam_roll = 0; roll_smooth = 0;
					flow_combo = 5; flow_pts = 230; flow_status_tx = 0; flow_status_ticks = 0;
					wipeout_ticks = 0; air_spin_accum = 0;
				}
				prev_options = options_btn;

				u8 phys_div_lim = (slow_mo_ticks > 0) ? 28 : 16;
				static u8 phys_div = 0;
				if (++phys_div < phys_div_lim) continue;
				phys_div = 0;
				if (slow_mo_ticks > 0) slow_mo_ticks--;

				// D-Pad Up = animation toggle, D-Pad Down = debug view mode
				u8 dpad = gamepadbuf.buf[8] & 0x0F;
				u8 dpad_up = (dpad == 0) ? 1 : 0;
				u8 dpad_right = (dpad == 2) ? 1 : 0;
				u8 dpad_down = (dpad == 4) ? 1 : 0;
				u8 dpad_left = (dpad == 6) ? 1 : 0;
				if (dpad_up && !prev_dpad_up) anim_en ^= 1;
				if (dpad_down && !prev_dpad_down) debug_view_mode = (debug_view_mode + 1) % 3;
				if (dpad_left && !prev_dpad_left) {
					ramp_x = char_x + ((512 * lut_sin((uint8_t)char_yaw)) >> 8);
					ramp_z = char_z + ((512 * lut_cos((uint8_t)char_yaw)) >> 8);
					ramp_dir = yaw_to_dir8((uint8_t)char_yaw);
					ramp_h = 255;
					ramp_persist = 1;
				}
				if (dpad_right && !prev_dpad_right) {
					u16 cx = (u16)(char_x + ((384 * lut_sin((uint8_t)char_yaw)) >> 8));
					u16 cy = (u16)char_y;
					u16 cz = (u16)(char_z + ((384 * lut_cos((uint8_t)char_yaw)) >> 8));
					u8 id = next_prim_id;
					next_prim_id = (next_prim_id >= 63) ? 20 : (u8)(next_prim_id + 1);
					write_prim(id, 1, 1, 0, 0x00A0, cx, cy, cz);
					register_prim_bins(id, cx, cy, cz, 0x00A0, 0);
				}
				prev_dpad_up = dpad_up;
				prev_dpad_right = dpad_right;
				prev_dpad_down = dpad_down;
				prev_dpad_left = dpad_left;
				if (anim_en) {
					if (++anim_div >= 3) {
						anim_div = 0;
						anim_phase = (anim_phase + 1) & 0xFF;
						if (anim_phase != anim_prev2) {
							anim_prev2 = anim_phase;
							if (slow_div_tog) anim_slow2 = (u8)(anim_slow2 + 1);
							slow_div_tog ^= 1;
						}
						static u8 wave_div = 0;
						wave_div ^= 1;
						if (wave_div) {
							wave_phase = (u16)(wave_phase + 1);
							if (wave_phase >= 512) wave_phase = 0;
							{
								u8 kk;
								for (kk = 0; kk < 3; kk++) {
									u16 w0 = (u16)(171 * kk + 64);
									wp_prev[kk] = (u8)(wave_phase & 0xFF);
									if (wave_phase < w0) {
										crest_upd[kk] = 0;
									} else if (wave_phase < (u16)(w0 + 16) && !crest_upd[kk]) {
										crest_h[kk] = (u8)(lfsr_step() & 7);
										crest_upd[kk] = 1;
									}
								}
							}
						}
					}
				}

				// Physics integrator (~60 Hz update loop)
				s16 left_stick_x = (s16)(gamepadbuf.buf[1] - 0x80);
				s16 left_stick_y = (s16)(gamepadbuf.buf[2] - 0x80);
				
				u8 in_water = (char_z > 5632 && (abs((int16_t)char_x) < water_radius) && (abs((int16_t)(char_z - 9216)) < water_radius)) ? 1 : 0;
				u8 tri_btn = (gamepadbuf.buf[8] & 0x80) ? 1 : 0;   // Triangle = nitro
				static u16 nitro_meter = 2040;
				static u8 nitro_lockout = 0;
				static u8 tri_prev = 0;
				static u8 boost_latch = 0;
				if (nitro_meter >= 1020) nitro_lockout = 0;
				if (tri_btn && !tri_prev) {
					boost_latch = nitro_lockout ? 1 : 0;
				} else if (!tri_btn && tri_prev) {
					boost_latch = 0;
				}
				tri_prev = tri_btn;
				u8 nitro_active = (tri_btn && !boost_latch && !nitro_lockout && nitro_meter > 0) ? 1 : 0;
				if (nitro_active) {
					if (nitro_meter > 3) nitro_meter -= 3;
					else { nitro_meter = 0; nitro_lockout = 1; }
				} else {
					if (nitro_meter < 2034) nitro_meter += 6;
					else nitro_meter = 2040;
				}
				s32 prev_char_x = char_x;
				s32 prev_char_z = char_z;
				if (grounded && flow_combo > 0) {
					static u8 f_dec_div = 0;
					f_dec_div++;
					u16 dec = (flow_combo >= 4) ? 1 : (flow_combo >= 2) ? ((f_dec_div & 1) ? 1 : 0) : (((f_dec_div & 3) == 0) ? 1 : 0);
					if (flow_pts > dec) {
						flow_pts -= dec;
					} else if (flow_combo > 1) {
						flow_combo--;
						flow_pts = FLOW_CAP[flow_combo] >> 1;
					} else {
						flow_pts = 0;
						flow_combo = 0;
					}
				}
				if (wipeout_ticks > 0) {
					wipeout_ticks--;
					char_speed = 0;
				}
				s16 max_spd = (in_water ? 148 : 124) + (nitro_active ? 56 : 0) + ((s16)flow_combo << 3) + ((gates_cleared & 2) ? 28 : 0);

				u8 r1_btn = (gamepadbuf.buf[9] & 0x02) ? 1 : 0;
				u8 l2_btn_surf = (gamepadbuf.buf[5] > 0x40) ? 1 : 0;
				static u8 prev_r1 = 0;
				static s8 drift_dir = 0;
				static u8 wave_snap_active = 0;
				static u8 prev_wave_snap = 0;
				static s8 snap_tx = 0, snap_tz = 0;
				static u8 wave_lip_coyote = 0;
				u8 drift_active = (r1_btn && grounded && wipeout_ticks == 0) ? 1 : 0;
				if (r1_btn && !prev_r1) {
					if (left_stick_x < -16) drift_dir = -1;
					else if (left_stick_x > 16) drift_dir = 1;
					else drift_dir = 0;
				}
				u8 turning = (left_stick_x > 20 || left_stick_x < -20) ? 1 : 0;
				u8 carve_boost = 0;
				wave_snap_active = 0;
				if (wave_lip_coyote > 0) wave_lip_coyote--;

				s32 wave_step_x = 0, wave_step_z = 0;
				uint8_t move_yaw = (uint8_t)char_yaw;

				if (drift_active) {
					if (wave_surf_active && wave_surf_s32 <= 256) {
						wave_snap_active = 1;
						drift_ticks = 0;
						if (!prev_wave_snap) {
							s32 tx = -(s32)wave_surf_sz;
							s32 tz =  (s32)wave_surf_sx;
							s32 cur_fx = lut_sin((uint8_t)char_yaw);
							s32 cur_fz = lut_cos((uint8_t)char_yaw);
							if ((tx * cur_fx + tz * cur_fz) < 0) {
								tx = -tx;
								tz = -tz;
							}
							snap_tx = (s8)tx;
							snap_tz = (s8)tz;
						}
						s32 lip_start = (s32)wave_surf_t0 >> 1;
						s32 lip_span = (s32)wave_surf_t1 - lip_start;
						if (lip_span < 128) lip_span = 128;
						s32 end_frac = ((s32)wave_surf_l32 - lip_start) * 16 / lip_span;
						if (end_frac < 0) end_frac = 0;
						if (end_frac > 16) end_frac = 16;

						s32 stick_h = -left_stick_y;
						s32 target_s32 = -480 + (stick_h * 2);
						if (end_frac >= 11) {
							s32 end_bias = ((end_frac - 11) * 420) / 5;
							target_s32 += end_bias;
						}
						if (target_s32 < -720) target_s32 = -720;
						if (target_s32 > -60) target_s32 = -60;

						s32 s_err = target_s32 - (s32)wave_surf_s32;
						s32 cross_step = s_err >> 6;
						if (cross_step > 4) cross_step = 4;
						if (cross_step < -4) cross_step = -4;

						uint8_t tan_yaw = dir_to_yaw((s32)snap_tx, (s32)snap_tz);
						uint8_t target_yaw = (uint8_t)(tan_yaw + (uint8_t)(s8)(cross_step << 1));
						s8 yd = (s8)(target_yaw - (uint8_t)char_yaw);
						char_yaw_fp = (char_yaw_fp + ((s16)yd << 1)) & 0xFFF;
						char_yaw = (char_yaw_fp >> 4) & 0xFF;

						s16 drift_spd = 108;
						if (char_speed < drift_spd) char_speed += 1;
						else if (char_speed > drift_spd) char_speed -= 1;

						s32 prop_step = (wave_surf_sx != 0 && wave_surf_sz != 0) ? 1 : 2;
						wave_step_x = (((s32)char_speed * lut_sin(tan_yaw)) >> 13) + (s32)wave_surf_sx * (cross_step + prop_step);
						wave_step_z = (((s32)char_speed * lut_cos(tan_yaw)) >> 13) + (s32)wave_surf_sz * (cross_step + prop_step);

						if (wave_surf_s32 > -280 || end_frac >= 10) {
							wave_lip_coyote = 12;
						}
					} else {
						if (drift_ticks < 26) drift_ticks++;
						if (left_stick_x > 36) drift_dir = 1;
						else if (left_stick_x < -36) drift_dir = -1;
						s16 raw_turn = (s16)drift_dir * 6 + (left_stick_x >> 4);
						if (drift_dir > 0 && raw_turn < 0) raw_turn = 0;
						if (drift_dir < 0 && raw_turn > 0) raw_turn = 0;
						s16 ramp = (drift_ticks > 10) ? (s16)(drift_ticks - 10) : 0;
						s16 yaw_step_fp = (raw_turn * ramp) >> 5;
						char_yaw_fp = (char_yaw_fp + yaw_step_fp) & 0xFFF;
						char_yaw = (char_yaw_fp >> 4) & 0xFF;
						s16 slip_ramp = (drift_ticks < 10) ? (s16)drift_ticks : 10;
						s8 slip_ang = (s8)(((s16)drift_dir * 12 * slip_ramp) / 10);
						move_yaw = (uint8_t)((uint8_t)char_yaw - (uint8_t)slip_ang);
						if (drift_ticks >= 16 && drift_charge < 45) drift_charge++;

						s16 drift_spd = in_water ? 116 : 104;
						if (char_speed < drift_spd) char_speed += 1;
						else if (char_speed > drift_spd) char_speed -= 1;
					}
				} else {
					drift_ticks = 0;
					if (prev_r1 && !r1_btn && drift_charge >= 10 && grounded) {
						s16 boost_add = (drift_charge >= 30) ? 95 : 55;
						char_speed += boost_add;
						if (char_speed > 255) char_speed = 255;
						mini_turbo_ticks = (drift_charge >= 30) ? 45 : 28;
						add_flow_pts((drift_charge >= 30) ? 95 : 45);
						if (drift_charge >= 30) {
							if (nitro_meter < 1790) nitro_meter += 250;
							else nitro_meter = 2040;
						}
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
					}
					drift_charge = 0;
					if (grounded && wipeout_ticks == 0) {
						if (left_stick_y < -12) {
							s16 spd_target = ((-left_stick_y) * max_spd) >> 7;
							if (spd_target > max_spd) spd_target = max_spd;
							if (char_speed < spd_target) char_speed += 2;
							if (char_speed > max_spd && slingshot_ticks == 0 && mini_turbo_ticks == 0) {
								char_speed -= 1;
							}
						} else if (left_stick_y > 12) {
							if (char_speed > 0 && turning) {
								if (char_speed > 44) char_speed -= 2;
								carve_boost = 1;
							} else if (char_speed > 0) {
								if (char_speed > 4) char_speed -= 4;
								else char_speed = 0;
							} else {
								if (char_speed > -48) char_speed -= 2;
							}
						} else {
							if (char_speed > 1) char_speed -= 1;
							else if (char_speed < -1) char_speed += 1;
							else char_speed = 0;
						}

						if (turning) {
							s16 abs_spd = (char_speed < 0) ? -char_speed : char_speed;
							s16 turn_gain = (abs_spd < 20) ? 16 : (56 - (abs_spd >> 3));
							if (carve_boost) turn_gain += 28;
							s16 yaw_step_fp = (left_stick_x * turn_gain) >> 10;
							char_yaw_fp = (char_yaw_fp + yaw_step_fp) & 0xFFF;
							char_yaw = (char_yaw_fp >> 4) & 0xFF;
						}
					}
				}

				prev_wave_snap = wave_snap_active;

				if (wave_snap_active && l2_btn_surf && wave_surf_id < 3) {
					if (wave_ext_id != wave_surf_id) {
						wave_ext_id = wave_surf_id;
						wave_ext_fp = 0;
					}
					if (wave_ext_fp < 120) wave_ext_fp++;
					wave_ext_hold = 120;
				} else if (wave_ext_hold > 0) {
					wave_ext_hold--;
				} else if (wave_ext_fp > 0) {
					wave_ext_fp--;
					if (wave_ext_fp == 0) wave_ext_id = 3;
				}
				wave_ext = wave_ext_fp >> 3;
				if (l2_btn_surf && !wave_snap_active) {
					ramp_persist = 0;
					if (ramp_h == 0) {
						ramp_x   = char_x + ((512 * lut_sin((uint8_t)char_yaw)) >> 8);
						ramp_z   = char_z + ((512 * lut_cos((uint8_t)char_yaw)) >> 8);
						ramp_dir = yaw_to_dir8((uint8_t)char_yaw);
					}
					if (ramp_h < 247) ramp_h += 8;
					else ramp_h = 255;
				} else if (!ramp_persist && ramp_h > 0) {
					if (ramp_h > 4) ramp_h -= 4;
					else ramp_h = 0;
				}

				if (wave_snap_active) {
					char_x += wave_step_x;
					char_z += wave_step_z;
				} else if (char_speed != 0) {
					uint8_t step_yaw = grounded ? move_yaw : air_move_yaw;
					s32 move_spd = (!grounded && char_speed > 0) ? (char_speed + (char_speed >> 2)) : char_speed;
					if (slingshot_ticks > 0 && move_spd > 0) move_spd += (move_spd >> 1);
					else if ((nitro_active || mini_turbo_ticks > 0) && move_spd > 0) move_spd += (move_spd >> 2);
					char_x += (move_spd * lut_sin(step_yaw)) >> 13;
					char_z += (move_spd * lut_cos(step_yaw)) >> 13;
				}
				
				// Ground collision and carving physics
				static s32 ground_y = 0;
				static s16 gx = 0, gz = 0; // Ground slope gradients
				
				// Evaluate ground height and slope at character position
				ground_y = eval_ground_y((int16_t)char_x, (int16_t)char_z, anim_phase, water_radius, wave_phase, crest_h[0], crest_h[1], crest_h[2], anim_slow2, &gx, &gz);
				{
					u8 ri;
					for (ri = 0; ri < 20; ri++) {
						s16 r = ruins_tbl[ri][2];
						s16 shp = ruins_tbl[ri][3];
						s32 hx = (shp == 3) ? (r << 1) : r;
						s32 hz = (shp == 3) ? (r >> 1) : r;
						s32 top = (shp == 2) ? (ground_y + (r << 1) + 128) : (ground_y + r);
						if (char_y < top) aabb_push(ruins_tbl[ri][0], ruins_tbl[ri][1], hx + 24, hz + 24);
					}
				}
				if (char_y < 128 && abs((int16_t)char_x) < 704 && abs((int16_t)(char_z - 7168)) < 320) {
					if (char_y >= 48) { if (ground_y < 64) ground_y = 64; }
					else aabb_push(0, 7168, 704, 320);
				}
				if (char_y < 1024 && abs((int16_t)(char_z - 7168)) < 180) {
					aabb_push(-480, 7168, 160, 180);
					aabb_push( 480, 7168, 160, 180);
				}
				if (char_y >= 600 && char_y < 960) aabb_push(0, 7168, 660, 160);
				if (char_y < 960 && abs((int16_t)(char_z - 13312)) < 160) {
					aabb_push(-8512, 13312, 140, 160);
					aabb_push(-7872, 13312, 140, 160);
				}
				if (char_y >= 700 && char_y < 900) aabb_push(-8192, 13312, 460, 120);
				if (char_y < 768 && abs((int16_t)(char_x + 23552)) < 1200 && abs((int16_t)(char_z - 9216)) < 2224) {
					s32 px, pz;
					for (px = -24576; px <= -22528; px += 2048)
						for (pz = 7168; pz <= 11264; pz += 4096)
							aabb_push(px, pz, 152, 152);
				}
				if (char_y >= 448 && char_y < 1344 && abs((int16_t)(char_z - 13312)) < 120) {
					aabb_push(7744, 13312, 100, 120);
					aabb_push(8640, 13312, 100, 120);
				}
				if (char_y >= 1200 && char_y < 1380) aabb_push(8192, 13312, 280, 120);
				
				if (!in_water && !drift_active && char_speed > 16) {
					char_x -= (gx >> 7);
					char_z -= (gz >> 7);
				}
				
				// Gentle FOV ramp in water
				if (in_water) {
					fov_scale = 128 + ((fov_scale - 128) * 7) / 8;
				}
				
				// Vertical hover spring-damper above ground_y + hover height when grounded
				hover_squash_fp += (0 - hover_squash_fp) >> 3;
				land_pitch_dip += (0 - land_pitch_dip) >> 3;
				s32 target_y = ground_y + 56 - (hover_squash_fp >> 4);
				if (mini_turbo_ticks > 0) mini_turbo_ticks--;
				if (slingshot_ticks > 0) slingshot_ticks--;
				u8 cross = (gamepadbuf.buf[8] & 0x20) ? 1 : 0;

				if (shockwave_r > 0) {
					shockwave_r += 12;
					if (shockwave_r > 768) shockwave_r = 0;
				}

				s16 fwd_slope = (s16)(((s32)gx * lut_sin((uint8_t)char_yaw) + (s32)gz * lut_cos((uint8_t)char_yaw)) >> 8);
				s16 slope_mag = (s16)(abs((int)gx) + abs((int)gz));

				// Slope-driven surf momentum: descending dunes/waves builds speed; climbing drains slightly unless boosting
				if (grounded)
				{
					if (fwd_slope < -16 && char_speed > 16)
					{
						// Downhill drop-in / wave-face pump (allows overspeed up to 255)
						s16 pump = (s16)((-fwd_slope - 16) >> 4);
						if (pump < 1)
							pump = 1;
						if (pump > 5)
							pump = 5;
						char_speed += pump;
						if (char_speed > 255)
							char_speed = 255;
					}
					else if (!in_water && !nitro_active && fwd_slope > 104)
					{
						char_speed -= (s16)((fwd_slope - 96) >> 3);
						if (char_speed < -24)
							char_speed = -24;
						if (char_speed <= 4)
						{
							char_x -= (gx >> 7);
							char_z -= (gz >> 7);
						}
					}
				}

				static u8 big_jump = 0;
				static u8 climb_ticks = 0, hang_ticks = 0, perfect_jump = 0, echo_fired = 0;
				static u8 coyote_ticks = 0, jump_buf_ticks = 0, launch_coyote = 0, wall_coyote = 0;

				// Wall-ride magnetism: activates on steep wave faces, dunes, or ruin walls at speed
				u8 on_launch = last_on_feature ? 1 : 0;
				u8 wall_ride = (grounded && on_launch && slope_mag > 112 && char_speed > 64) ? 1 : 0;
				if (fwd_slope > 12)
					climb_ticks = 10;
				else if (climb_ticks)
					climb_ticks--;
				u8 at_crest = (fwd_slope <= 8) && (climb_ticks != 0);

				if (grounded)
				{
					coyote_ticks = 6;
					if (on_launch)
						launch_coyote = 8;
					else if (launch_coyote)
						launch_coyote--;
					if (wall_ride)
						wall_coyote = 8;
					else if (wall_coyote)
						wall_coyote--;
				}
				else
				{
					if (coyote_ticks)
						coyote_ticks--;
					if (launch_coyote)
						launch_coyote--;
					if (wall_coyote)
						wall_coyote--;
				}

				if (cross && !prev_cross)
					jump_buf_ticks = 6;
				else if (jump_buf_ticks)
					jump_buf_ticks--;

				u8 can_jump = (grounded || (coyote_ticks > 0)) && (wipeout_ticks == 0);
				u8 perfect = (launch_coyote > 0) && (at_crest || (wall_coyote > 0));

				u8 r1_lip_launch = (prev_r1 && !r1_btn && (wave_lip_coyote > 0) && can_jump) ? 1 : 0;

				if ((can_jump && jump_buf_ticks > 0) || r1_lip_launch)
				{
					grounded = 0;
					coyote_ticks = 0;
					jump_buf_ticks = 0;
					wave_lip_coyote = 0;
					air_ticks = 0;
					air_move_yaw = (uint8_t)char_yaw;
					if (r1_lip_launch) {
						add_flow_pts(70);
					}
					if (r1_lip_launch && char_speed < 176) char_speed = 176;
					s16 spd_bonus = (char_speed > 0) ? (char_speed >> 1) : 0;

					if (perfect || r1_lip_launch)
					{
						// Perfect-Crest: soaring Sword of the Sea launch + Apex Echo-Call
						char_vy_fp = (15 << 4) + (spd_bonus >> 1);
						big_jump = 1;
						perfect_jump = 1;
						echo_fired = 0;
						hang_ticks = 0;
					}
					else if ((launch_coyote > 0) && (fwd_slope > 12 || slope_mag > 60) && char_speed >= 96)
					{
						// Big Jump: riding up a wave face, dune, or ramp at speed
						char_vy_fp = (12 << 4) + (spd_bonus >> 2);
						big_jump = 1;
						perfect_jump = 0;
						echo_fired = 0;
						hang_ticks = 0;
					}
					else
					{
						// Small Hop: crisp, snappy hover-board ollie
						char_vy_fp = 9 << 4;
						big_jump = 0;
						perfect_jump = 0;
						echo_fired = 0;
						hang_ticks = 0;
					}
				}
				else if (grounded)
				{
					if (char_y - target_y > (wall_ride ? 160 : 48))
					{
						// Drop off sharp ledge naturally without launching upward
						grounded = 0;
						char_vy_fp = 0;
						big_jump = 0;
						air_ticks = 0;
						air_move_yaw = (uint8_t)char_yaw;
					}
					else
					{
						// Hug surface smoothly over every dune & wave
						char_y = target_y;
						char_vy_fp = 0;
						big_jump = 0;
						air_ticks = 0;
					}
					air_spin_accum = 0;
				}
				else
				{
					if (perfect_jump && !echo_fired && char_vy_fp <= 0)
					{
						echo_fired = 1;
						hang_ticks = 26;
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
					}
					s32 grav;
					if (hang_ticks != 0)
					{
						hang_ticks--;
						grav = 1;
					}
					else if (big_jump)
					{
						if (char_vy_fp > 64)
							grav = 2;
						else if (char_vy_fp > -64)
							grav = 1;
						else
							grav = 2;
					}
					else
					{
						grav = (char_vy_fp > 32 || char_vy_fp < -32) ? 3 : 2;
					}
					if (air_ticks >= 120 && (left_stick_x > 16 || left_stick_x < -16)) {
						s16 spin_step = (s16)(left_stick_x >> 2);
						char_yaw_fp = (char_yaw_fp + spin_step) & 0xFFF;
						char_yaw = (char_yaw_fp >> 4) & 0xFF;
						air_spin_accum += (u16)((spin_step < 0) ? -spin_step : spin_step);
						if (air_spin_accum >= 1800) {
							air_spin_accum -= 1800;
							if (stunt_combo < 4) stunt_combo++;
							add_flow_pts(110);
							if (nitro_meter < 1840) nitro_meter += 200;
							else nitro_meter = 2040;
							land_x = char_x;
							land_z = char_z;
							shockwave_r = 32;
							flow_status_tx = 1;
							flow_status_ticks = 45;
						}
					}
					char_vy_fp -= (s16)grav;
					char_y += (char_vy_fp >> 4);
					air_ticks++;

					if (char_y <= target_y)
					{
						last_fall_vy = (char_vy_fp < 0) ? (-char_vy_fp) : 48;
						grounded = 1;
						char_y = target_y;
						char_vy_fp = 0;
						if (air_ticks >= 18)
						{
							land_x = char_x;
							land_z = char_z;
							shockwave_r = 32;
						}
						s8 yaw_err_s = (s8)((uint8_t)char_yaw - air_move_yaw);
						s16 yaw_err = (yaw_err_s < 0) ? -yaw_err_s : yaw_err_s;
						if ((stunt_combo > 0 || air_spin_accum > 400) && (yaw_err > 36)) {
							wipeout_ticks = 60;
							flow_combo = 0;
							flow_pts = 0;
							flow_status_tx = 3;
							flow_status_ticks = 60;
							char_speed = 0;
							hover_squash_fp = 240;
							land_pitch_dip = -24;
						} else {
							s32 sq = (s32)last_fall_vy;
							if (sq > 240) sq = 240;
							hover_squash_fp = sq;
							land_pitch_dip = -14;
							if (stunt_combo > 0) {
								add_flow_pts((u16)(120 + (stunt_combo * 30)));
								flow_status_tx = 2;
								flow_status_ticks = 50;
								if (nitro_meter < 1840) nitro_meter += 200;
								else nitro_meter = 2040;
								char_speed += (s16)(24 + (stunt_combo << 4) + (flow_combo << 3));
								if (char_speed > 255) char_speed = 255;
								mini_turbo_ticks = 26;
							}
						}
						stunt_combo = 0;
						air_spin_accum = 0;
						big_jump = 0;
						perfect_jump = 0;
						echo_fired = 0;
						hang_ticks = 0;
						air_ticks = 0;
					}
				}
				prev_cross = cross;
				prev_r1 = r1_btn;
				u8 speed_fov = (nitro_active || (mini_turbo_ticks > 0) || (slingshot_ticks > 0) || (char_speed >= 165) || (flow_combo >= 2 && char_speed >= 140)) ? 1 : 0;
				score_up_ev = 0;
				score_dn_ev = 0;
				if (flow_combo > score_combo_ref) {
					score_up_ev = 1;
					score_pts_ref = flow_pts;
				} else if (flow_combo < score_combo_ref) {
					score_dn_ev = 1;
					score_pts_ref = flow_pts;
				} else if (flow_pts >= score_pts_ref) {
					score_pts_ref = flow_pts;
				} else if ((score_pts_ref - flow_pts) >= 40 && score_sfx_cd == 0) {
					score_dn_ev = 1;
					score_pts_ref = flow_pts;
					score_sfx_cd = 40;
				}
				if (score_sfx_cd) score_sfx_cd--;
				score_combo_ref = flow_combo;
				flags = (u32)wall_ride | ((u32)speed_fov << 1) | ((u32)perfect_jump << 2)
				      | ((u32)grounded << 3) | ((u32)score_up_ev << 4) | ((u32)score_dn_ev << 5);

				// Unclimbable Zone 0 side/south basin walls
				if (prev_char_z < 4352 && abs((int16_t)prev_char_x) <= 8192) {
					if (char_z < 4352) {
						if (char_x < -8064) char_x = -8064;
						if (char_x >  8064) char_x =  8064;
						if (char_z < -9088) char_z = -9088;
					}
				} else if (char_z < 4352 && abs((int16_t)char_x) > 8064) {
					char_z = 4352;
				}
				
				if (char_x < -28672) char_x = -28672;
				if (char_x >  28672) char_x =  28672;
				if (char_z < -28672) char_z = -28672;
				if (char_z >  28672) char_z =  28672;
				
				// L2 monument rise & draining foam collar
				u8 l2_down = (gamepadbuf.buf[5] > 0x40) ? 1 : 0;
				u8 r2_btn = (gamepadbuf.buf[6] > 0x40) ? 1 : 0;
				prev_l2_down = l2_down;
				
				prev_r2_down = r2_btn;
				
				u8 r3 = (gamepadbuf.buf[9] & 0x80) ? 1 : 0;
				if (r3 && !prev_r3) {
					cam_recenter = 1;
				}
				prev_r3 = r3;

				s16 right_stick_x = (s16)(gamepadbuf.buf[3] - 0x80);
				s16 right_stick_y = (s16)(gamepadbuf.buf[4] - 0x80);
				u8 any_input = (turning || left_stick_y < -16 || left_stick_y > 16 || right_stick_x > 16 || right_stick_x < -16 || right_stick_y > 16 || right_stick_y < -16 || cross || r1_btn || l2_down || r2_btn || tri_btn) ? 1 : 0;
				if (any_input) attract_idle_ticks = 0;
				else if (attract_idle_ticks < 950) attract_idle_ticks++;
				
				if (right_stick_x > 16 || right_stick_x < -16 || right_stick_y > 16 || right_stick_y < -16) {
					cam_recenter = 0;
					cam_idle_ticks = 0;
					cam_yaw_fp = (cam_yaw_fp + (right_stick_x >> 4)) & 0xFFF;
					cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
					// Update cam_pitch_fp (10-bit, clamped to [-160, 160] -> ±40 in 8-bit)
					s32 pitch_delta = (right_stick_y >> 5);
					cam_pitch_fp += pitch_delta;
					if (cam_pitch_fp > 160) cam_pitch_fp = 160;
					if (cam_pitch_fp < -160) cam_pitch_fp = -160;
				} else if (cam_recenter && grounded) {
					s8 yaw_diff = (s8)((uint8_t)char_yaw - (uint8_t)cam_yaw);
					u8 yaw_ok = (yaw_diff >= -1 && yaw_diff <= 1) ? 1 : 0;
					u8 pitch_ok = (cam_pitch_fp >= -2 && cam_pitch_fp <= 2) ? 1 : 0;
					if (!yaw_ok) {
						cam_yaw_fp = (cam_yaw_fp + (((s16)yaw_diff << 4) >> 5)) & 0xFFF;
						cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
					}
					if (!pitch_ok) {
						cam_pitch_fp -= (cam_pitch_fp > 0) ? 2 : -2;
					} else {
						cam_pitch_fp = 0;
					}
					if (yaw_ok && pitch_ok) cam_recenter = 0;
				} else if (wave_snap_active) {
					s32 wave_on_right = (s32)wave_surf_sx * (s32)snap_tz - (s32)wave_surf_sz * (s32)snap_tx;
					s8 side_off = (wave_on_right >= 0) ? 28 : -28;
					uint8_t surf_cam_yaw = (uint8_t)((uint8_t)char_yaw + (uint8_t)side_off);
					s8 yaw_diff = (s8)(surf_cam_yaw - (uint8_t)cam_yaw);
					cam_yaw_fp = (cam_yaw_fp + (((s16)yaw_diff << 4) >> 5)) & 0xFFF;
					cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
				} else if (drift_active) {
					s8 yaw_diff = (s8)((uint8_t)char_yaw - (uint8_t)cam_yaw);
					if (yaw_diff > 10 || yaw_diff < -10) {
						cam_yaw_fp = (cam_yaw_fp + (((s16)yaw_diff << 4) >> 6)) & 0xFFF;
						cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
					}
				} else {
					if (attract_idle_ticks >= 900) {
						cam_yaw_fp = (cam_yaw_fp + 2) & 0xFFF;
						cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
					} else {
						if (cam_idle_ticks < 1000) cam_idle_ticks++;
						if (grounded && cam_idle_ticks > 90 && char_speed > 20) {
							s8 yaw_diff = (s8)((uint8_t)char_yaw - (uint8_t)cam_yaw);
							cam_yaw_fp = (cam_yaw_fp + (((s16)yaw_diff << 4) >> 7)) & 0xFFF;
							cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
						}
					}
				}
				
				// Derive cam_pitch and cam_roll from 10-bit fixed point values
				if (!grounded && big_jump) {
					if (air_pitch_bias < 28) air_pitch_bias += 1;
				} else if (air_pitch_bias > 0) {
					air_pitch_bias -= 1;
				}
				if (cam_idle_ticks > 90 && char_speed > 20 && !(right_stick_y > 16 || right_stick_y < -16)) {
					if (cam_pitch_fp > 1) cam_pitch_fp -= 1;
					else if (cam_pitch_fp < -1) cam_pitch_fp += 1;
				}
				s32 pitch_total = cam_pitch_fp + air_pitch_bias;
				if (pitch_total > 160) pitch_total = 160;
				if (pitch_total < -160) pitch_total = -160;
				cam_pitch = pitch_total >> 2;
				cam_roll = cam_roll_fp >> 2;
				
				// Surface-aligned surfboard tilt computation (~60 Hz physics loop)
				// Forward basis: fx = lut_sin((uint8_t)char_yaw), fz = lut_cos((uint8_t)char_yaw)
				// Right basis: rx = fz, rz = -fx
				s16 fx = lut_sin((uint8_t)char_yaw);
				s16 fz = lut_cos((uint8_t)char_yaw);
				s16 rx = fz;
				s16 rz = -fx;
				
				// Compute target pitch and roll based on ground slope and character speed
				s16 target_pitch, target_roll;
				if (grounded) {
					if (wipeout_ticks > 0) {
						target_pitch = 0;
						target_roll = 96;
					} else {
						target_pitch = ((gx * fx + gz * fz) >> 9);
						target_roll = ((gx * rx + gz * rz) >> 9);
						target_pitch += land_pitch_dip;
						if (drift_active) {
							s16 r_ramp = (drift_ticks < 10) ? (s16)drift_ticks : 10;
							target_roll += (s16)(((s16)drift_dir * 20 * r_ramp) / 10);
						}
						if (target_pitch > 48) target_pitch = 48;
						if (target_pitch < -48) target_pitch = -48;
						if (target_roll > 48) target_roll = 48;
						if (target_roll < -48) target_roll = -48;
					}
				} else {
					target_pitch = (left_stick_y > 16 || left_stick_y < -16) ? (s16)(left_stick_y >> 3) : 6;
					target_roll  = (air_ticks >= 120 && (left_stick_x > 16 || left_stick_x < -16)) ? (s16)(left_stick_x >> 1) : 0;
				}
				
				// Low-pass smooth: char_pitch += (target_pitch - char_pitch) >> 2; char_roll += (target_roll - char_roll) >> 2;
				char_pitch += (target_pitch - char_pitch) >> 2;
				char_roll += (target_roll - char_roll) >> 2;
				
				// Terrain-banked camera roll (sideways dune slope relative to board, slowly smoothed)
				s16 side_slope = (s16)(((s32)gx * lut_cos((uint8_t)char_yaw) - (s32)gz * lut_sin((uint8_t)char_yaw)) >> 8);
				s16 target_roll_cam = wave_snap_active ? 0 : (side_slope >> 1);
				s16 roll_lim = drift_active ? 24 : (3 * 16);
				if (target_roll_cam > roll_lim) target_roll_cam = roll_lim;
				if (target_roll_cam < -roll_lim) target_roll_cam = -roll_lim;
				roll_smooth += (target_roll_cam - roll_smooth) >> 5;
				cam_roll_fp = roll_smooth;
				cam_roll = roll_smooth >> 4;
				
				static s32 cam_dist_smooth = 640;
				s32 cam_dist_tgt = wave_snap_active ? 780 : ((!grounded && big_jump) ? 760 : (drift_active ? 700 : 640));
				cam_dist_smooth += (cam_dist_tgt - cam_dist_smooth) >> 4;
				s32 cam_dist = cam_dist_smooth;
				u8 cy0 = (uint8_t)cam_yaw;
				u8 cy1 = (uint8_t)(cy0 + 1);
				s32 cyf = (s32)(cam_yaw_fp & 0xF);
				s32 cam_sin = lut_sin(cy0) + (((lut_sin(cy1) - lut_sin(cy0)) * cyf) >> 4);
				s32 cam_cos = lut_cos(cy0) + (((lut_cos(cy1) - lut_cos(cy0)) * cyf) >> 4);
				s32 cam_offset_x = (cam_dist * cam_sin) >> 8;
				s32 cam_offset_z = (cam_dist * cam_cos) >> 8;
				
				origin_x = char_x - cam_offset_x;
				origin_z = char_z - cam_offset_z;
				s32 cam_y_off = wave_snap_active ? 260 : (drift_active ? 270 : 320);
				s32 cam_y_target = char_y + cam_y_off;
				int16_t ground_height = eval_ground_y((int16_t)origin_x, (int16_t)origin_z, anim_phase, water_radius, wave_phase, crest_h[0], crest_h[1], crest_h[2], anim_slow2, NULL, NULL);
				if (cam_y_target < ground_height + 90) {
					cam_y_target = ground_height + 90;
				}
				cam_y_fp += ((cam_y_target << 4) - cam_y_fp) >> 4;
				origin_y = cam_y_fp >> 4;
				
				s32 fish_vx, fish_vz;
				u32 fish_fb = ((fish_lfsr >> 31) ^ (fish_lfsr >> 21) ^ (fish_lfsr >> 1) ^ fish_lfsr) & 1u;
				fish_lfsr = (fish_lfsr >> 1) | (fish_fb << 31);

				s32 cax = (char_x < 0) ? -char_x : char_x;
				s32 cwz = char_z - 9216;
				s32 caz = (cwz < 0) ? -cwz : cwz;
				s32 cmx = (cax > caz) ? cax : caz;
				s32 cmn = (cax < caz) ? cax : caz;
				u8 char_in_pond = (char_z > 5632 && (cmx + (cmn >> 1)) < (s32)water_radius) ? 1 : 0;

				if (--fish_wdiv == 0) { fish_wdiv = 3; fish_wander = (u8)(fish_wander + (fish_fb ? 1 : 0xFF)); }

				if (char_in_pond) {
					if (--fish_retime == 0) {
						fish_retime = 48 + (u8)(fish_lfsr & 0x1F);
						fish_wander = (u8)(fish_wander + (u8)(s8)((((fish_lfsr >> 4) & 0x7) - 4)));
						fish_off_r = (s16)(fish_off_r + (s16)(((((fish_lfsr >> 8) & 0xF) - 8) << 2)));
						if (fish_off_r < 384) fish_off_r = 384;
						if (fish_off_r > 896) fish_off_r = 896;
					}
					s32 fox = ((fish_off_r * (s32)lut_sin(fish_wander)) >> 8);
					s32 foc = ((fish_off_r * (s32)lut_cos(fish_wander)) >> 8);
					s32 fdx = char_x + fox - fish_x;
					s32 fdz = char_z + foc - fish_z;
					fish_vx = fdx >> 6;
					fish_vz = fdz >> 6;
					if (fish_vx > 12) fish_vx = 12; else if (fish_vx < -12) fish_vx = -12;
					if (fish_vz > 12) fish_vz = 12; else if (fish_vz < -12) fish_vz = -12;
				} else {
					s32 fax = (fish_x < 0) ? -fish_x : fish_x;
					s32 fwz = fish_z - 9216;
					s32 faz = (fwz < 0) ? -fwz : fwz;
					s32 fmx = (fax > faz) ? fax : faz;
					s32 fmn = (fax < faz) ? fax : faz;
					if ((fmx + (fmn >> 1)) > ((s32)water_radius - 256) || fish_z < 5888) {
						s32 txx = -fish_x;
						s32 tzz = 9216 - fish_z;
						s32 savx = (txx < 0) ? -txx : txx;
						s32 savz = (tzz < 0) ? -tzz : tzz;
						u8 oct = (savx > (savz << 1)) ? 4 : (savz > (savx << 1)) ? 0 : (savx > savz) ? 3 : 1;
						u8 da;
						if (txx >= 0 && tzz >= 0) da = (u8)(oct << 4);
						else if (txx >= 0 && tzz < 0) da = (u8)((8 - oct) << 4);
						else if (txx < 0 && tzz < 0) da = (u8)((8 + oct) << 4);
						else da = (u8)((16 - oct) << 4);
						s8 dd = (s8)(da - fish_wander);
						if (dd > 1) fish_wander = (u8)(fish_wander + 1);
						else if (dd < -1) fish_wander = (u8)(fish_wander - 1);
					}
					fish_vx = (lut_sin(fish_wander) * 4) >> 8;
					fish_vz = (lut_cos(fish_wander) * 4) >> 8;
				}
				
				fish_svx = (s16)(fish_svx + (((s32)fish_vx - fish_svx) >> 2));
				fish_svy = (s16)(fish_svy + (((s32)fish_vz - fish_svy) >> 2));
				// Compute 16-direction coarse heading (0..255 in steps of 16) into fish_yaw
				if (fish_svx != 0 || fish_svy != 0) {
					s32 avx = (fish_svx < 0) ? -fish_svx : fish_svx;
					s32 avz = (fish_svy < 0) ? -fish_svy : fish_svy;
					u8 oct = (avx > (avz << 1)) ? 4 : (avz > (avx << 1)) ? 0 : (avx > avz) ? 3 : 1;
					if (fish_svx >= 0 && fish_svy >= 0) fish_yaw = (u8)(oct << 4);
					else if (fish_svx >= 0 && fish_svy < 0) fish_yaw = (u8)((8 - oct) << 4);
					else if (fish_svx < 0 && fish_svy < 0) fish_yaw = (u8)((8 + oct) << 4);
					else fish_yaw = (u8)((16 - oct) << 4);
				}
				fish_x += fish_vx;
				fish_z += fish_vz;
				
				// Zone 1: 3-Beat Slow-Mo Shrine 1 FSM + Direct Orb Touch + Relic Homing + Flood + R2 Slingshot
				{
					u8 l2_btn = (gamepadbuf.buf[5] > 0x40) ? 1 : 0;
					u8 r2_btn = (gamepadbuf.buf[6] > 0x40) ? 1 : 0;
					u8 orb_touch = (orb_r > 0 && abs((int16_t)char_x) < 240 && abs((int16_t)(char_z - 7168)) < 240 && char_y > 280) ? 1 : 0;
					if (z1_state == 0 && char_z >= 6200 && char_z <= 6900 && abs((int16_t)char_x) < 384) {
						z1_state = 1;
						slow_mo_ticks = 45;
					} else if (z1_state == 1 && l2_btn && ramp_h > 120) {
						z1_state = 2;
						slow_mo_ticks = 0;
					}
					if (orb_r > 0 && (orb_touch || (z1_state == 2 && !grounded && char_vy_fp <= 0 && char_z > 6700))) {
						orb_r = 0;
						water_target = 0x1800;
						gates_cleared |= 1;
						relic_homing = 1;
						relic_unlocked = 1;
						add_flow_pts(200);
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
						z1_state = 3;
						slow_mo_ticks = 35;
					}
					if (!(gates_cleared & 2) && abs((int16_t)(char_x + 8192)) < 420 && abs((int16_t)(char_z - 13312)) < 420 && char_y > 160) {
						gates_cleared |= 2;
						if (water_target < 0x3000) water_target = 0x3000;
						nitro_meter = 2040;
						add_flow_pts(250);
						relic_x = -8192; relic_y = 512; relic_z = 13312;
						relic_en = 1; relic_homing = 1;
						land_x = char_x; land_z = char_z; shockwave_r = 32;
					}
					if (!(gates_cleared & 4) && abs((int16_t)(char_x - 8192)) < 320 && abs((int16_t)(char_y - 896)) < 320 && abs((int16_t)(char_z - 13312)) < 180) {
						gates_cleared |= 4;
						water_target = 0x5000;
						nitro_meter = 2040;
						add_flow_pts(350);
						relic_x = 8192; relic_y = 896; relic_z = 13312;
						relic_en = 1; relic_homing = 1;
						land_x = char_x; land_z = char_z; shockwave_r = 32;
					}
					if (z1_state == 3 && (grounded || r2_btn)) {
						if (grounded && wipeout_ticks == 0) { z1_state = 4; drift_hint_ticks = 180; }
						slow_mo_ticks = 0;
					}
					if (water_radius < water_target) {
						water_radius += 32;
						if (water_radius > water_target) water_radius = water_target;
					}
					if (relic_homing && relic_en) {
						relic_x += (char_x - relic_x) >> 2;
						relic_y += (char_y - relic_y) >> 2;
						relic_z += (char_z - relic_z) >> 2;
						if (abs((int16_t)(char_x - relic_x)) < 24 && abs((int16_t)(char_z - relic_z)) < 24) {
							relic_en = 0;
							relic_homing = 0;
						}
					}
					if (relic_unlocked && !grounded && char_vy_fp < 32 && r2_btn) {
						arc_active = 1;
						char_vy_fp -= 2;
						arc_dir = yaw_to_dir8(air_move_yaw);
						arc_x = char_x + ((char_speed * lut_sin(air_move_yaw)) >> 9);
						arc_z = char_z + ((char_speed * lut_cos(air_move_yaw)) >> 9);
						if (arc_depth < 239) arc_depth += 16;
						else arc_depth = 255;
					} else if (grounded && arc_active) {
						char_speed = 255;
						slingshot_ticks = 75;
						if (nitro_meter < 1640) nitro_meter += 400;
						else nitro_meter = 2040;
						add_flow_pts(140);
						arc_x = char_x;
						arc_z = char_z;
						arc_depth = 255;
						arc_hold_ticks = 180;
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
						arc_active = 0;
					} else {
						if (grounded) arc_active = 0;
						if (arc_hold_ticks > 0) {
							arc_hold_ticks--;
						} else if (arc_depth > 0) {
							static u8 arc_dec_div = 0;
							arc_dec_div ^= 1;
							if (arc_dec_div) arc_depth--;
						}
					}
					if (z1_state == 1)      prompt_id = 1;
					else if (z1_state == 2) prompt_id = 2;
					else if (z1_state == 3) prompt_id = 3;
					else if (drift_hint_ticks > 0) { drift_hint_ticks--; prompt_id = 4; }
					else                    prompt_id = 0;
				}

				// Send physics registers once per 60 Hz tick
				boost_bar_tx = (u8)(nitro_meter >> 5);
				if (boost_bar_tx > 63) boost_bar_tx = 63;
				flow_bar_tx = (flow_combo > 0) ? (u8)((flow_pts * 63u) / FLOW_CAP[flow_combo]) : 0;
				if (flow_bar_tx > 63) flow_bar_tx = 63;
				if (flow_status_ticks > 0) {
					flow_status_ticks--;
					if (flow_status_ticks == 0) flow_status_tx = 0;
				}
				ability_bits_tx = (u8)((nitro_active ? 1 : 0) | ((ramp_h > 0 || wave_ext > 0) ? 2 : 0) | ((arc_active || arc_depth > 0) ? 4 : 0) | (drift_active ? 8 : 0));
				phys_send_frame();
			}
		} else if (GetUsbTaskState() == USB_STATE_ERROR) {
			if (!errorflag) {
				errorflag = 1;
			}
		} else {
			if (runningdebugflag) {
				runningdebugflag = 0;
				MAX3421E_init();
				USB_init();
			}
			errorflag = 0;
		}

	}
    cleanup_platform();
	return 0;
}
