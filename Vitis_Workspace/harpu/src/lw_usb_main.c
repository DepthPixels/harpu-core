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
static struct { u8 en; s16 x, y, z; u16 r; } shadow[64];
static u8 next_prim_id;
static u16 test_stamp_idx;
static u8 wr_strobe;
static u8 phys_strobe;
static u8 r2_down;
static u8 prev_r2_down;
static u8 prev_l2_down;
static u8 prev_circle;
static u8 prev_dpad_up;
static u8 prev_dpad_down;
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
static u8 anim_slow_div = 0;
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
static s32 relic_x = 0, relic_y = 0x0300, relic_z = 0x2000;
static u8 last_on_feature = 0;
static s32 fish_x = 0, fish_z = 9216;
static s16 last_fall_vy = 0;
static u8 fish_yaw = 0;
static u32 fish_lfsr = 0xACE1u;
static u8 fish_wander = 0;
static s16 fish_off_r = 640;
static u8 fish_retime = 24;
static u8 fish_wdiv = 3;
static s16 fish_svx = 0, fish_svy = 0;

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
    phys_write_reg(11, (u32)(u16)relic_y);
}

static int16_t eval_ground_y(int16_t x, int16_t z, uint8_t anim_phase, int16_t water_radius, int16_t *out_gx, int16_t *out_gz) {
    int16_t ax = (x < 0) ? -x : x;
    int16_t wz = z - 9216;
    int16_t az = (wz < 0) ? -wz : wz;
    int16_t mx = (ax > az) ? ax : az;
    int16_t mn = (ax < az) ? ax : az;
    int16_t world_r = mx + (mn >> 1);
    int16_t depth = water_radius - world_r;
    int16_t z_margin = z - 4352;
    if (z_margin < depth) depth = z_margin;
    int16_t wave_blend = (depth <= 0) ? 0 : (depth >= 512) ? 255 : (depth >> 1);

    uint8_t theta1   = (uint8_t)((x >> 3) + (z >> 4));
    uint8_t theta2   = (uint8_t)((z >> 2) - (x >> 2) - anim_phase);
    uint8_t theta_d2 = (uint8_t)((z >> 4) - (x >> 3));
    uint8_t theta3   = (uint8_t)((x >> 2) + (z >> 2) + (anim_phase >> 1));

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
    if (u > 256) u = 256;
    int16_t u2 = (int16_t)(((int32_t)u * u) >> 8);
    int16_t bell = 256 - u2;
    int16_t b2 = (int16_t)(((int32_t)bell * bell) >> 8);
    int16_t dh = 0, gz_raw = 0;
    if (b2 > 0 && ax < 8448) {
        dh = (b2 << 1) + b2 + (b2 >> 1);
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
    } else if (water_radius > 0x0600 && z > 5632 && (world_r + 512) < water_radius) {
        int16_t ww_phase = (int16_t)((z - 6144 + ((int16_t)xt - 64) - ((int16_t)anim_phase << 3)) & 0x0FFF);
        int16_t ww_z = ww_phase - 2048;
        int16_t ww_az = (ww_z < 0) ? -ww_z : ww_z;
        int16_t sw_u = (ww_az >= 512) ? 256 : (int16_t)(ww_az >> 1);
        int16_t sw_u2 = (int16_t)(((int32_t)sw_u * sw_u) >> 8);
        int16_t sw_bell = 256 - sw_u2;
        int16_t sw_b2 = (int16_t)(((int32_t)sw_bell * sw_bell) >> 8);
        if (sw_b2 > 0) {
            sw_h = sw_b2 + (sw_b2 >> 2);
            int16_t sw_ub = (int16_t)(((int32_t)sw_u * sw_bell) >> 9);
            sw_gz = (ww_z < 0) ? sw_ub : -sw_ub;
        }
    }
    int16_t wall_h = 0, wall_gx = 0, wall_gz = 0;
    if (z < 4352) {
        if (ax > 8192) {
            int16_t wx = ax - 8192;
            wall_h = (wx > 512) ? 2048 : (int16_t)(wx << 2);
            wall_gx = (x < 0) ? -768 : 768;
        }
        if (z < -9216) {
            int16_t ws = -9216 - z;
            int16_t wsh = (ws > 512) ? 2048 : (int16_t)(ws << 2);
            if (wsh > wall_h) wall_h = wsh;
            wall_gz = -768;
        }
    }
    if (out_gx != NULL) last_on_feature = (dh > 32 || sw_h > 32) ? 1 : 0;
    int16_t dune_add = dh + sw_h + wall_h;
    int16_t dune_gz = gz_raw + sw_gz + wall_gz;
    int16_t dune_gx = ((xp & 0x80) ? -((gz_raw + sw_gz) >> 3) : ((gz_raw + sw_gz) >> 3)) + wall_gx;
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
		shadow[id].en = 0;
	}
	next_prim_id = 0;
	test_stamp_idx = 0;
}

static void register_prim_bins(u8 id, u16 x, u16 y, u16 z, u16 r) {
	int sx = (int)(s16)x, sy = (int)(s16)y, sz = (int)(s16)z, sr = (int)r;
	u8 bx0 = clamp15(((sx - sr) >> 8) + 8);
	u8 bx1 = clamp15(((sx + sr) >> 8) + 8);
	u8 by0 = clamp15(((sy - sr) >> 8) + 8);
	u8 by1 = clamp15(((sy + sr) >> 8) + 8);
	u8 bz0 = clamp15(((sz - sr) >> 8) + 8);
	u8 bz1 = clamp15(((sz + sr) >> 8) + 8);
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

static BYTE addr = 1; 				//hard-wired USB address
const char* const devclasses[] = { " Uninitialized", " HID Keyboard", " HID Mouse", " Mass storage", " DualSense " };

BYTE GetDriverandReport() {
	BYTE i;
	BYTE rcode;
	BYTE device = 0xFF;
	BYTE tmpbyte;

	DEV_RECORD* tpl_ptr;
	xil_printf("Reached USB_STATE_RUNNING (0x40)\n");
	for (i = 1; i < USB_NUMDEVICES; i++) {
		tpl_ptr = GetDevtable(i);
		if (tpl_ptr->epinfo != NULL) {
			xil_printf("Device: %d", i);
			xil_printf("%s \n", devclasses[tpl_ptr->devclass]);
			device = tpl_ptr->devclass;
		}
	}
	if (device != 4) { // Only for kb and mouse
		//Query rate and protocol
		rcode = XferGetIdle(addr, 0, hid_device.interface, 0, &tmpbyte);
		if (rcode) {   //error handling
			xil_printf("GetIdle Error. Error code: ");
			xil_printf("%x \n", rcode);
		} else {
			xil_printf("Update rate: ");
			xil_printf("%x \n", tmpbyte);
		}
		xil_printf("Protocol: ");
		rcode = XferGetProto(addr, 0, hid_device.interface, &tmpbyte);
		if (rcode) {   //error handling
			xil_printf("GetProto Error. Error code ");
			xil_printf("%x \n", rcode);
		} else {
			xil_printf("%d \n", tmpbyte);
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

  BYTE rcode;
	BOOT_MOUSE_REPORT buf;		//USB mouse report
	BOOT_KBD_REPORT kbdbuf;
	GAMEPAD_REPORT gamepadbuf; // gamepad report

	BYTE runningdebugflag = 0;//flag to dump out a bunch of information when we first get to USB_STATE_RUNNING
	BYTE errorflag = 0; //flag once we get an error device so we don't keep dumping out state info
	BYTE device;

	xil_printf("initializing MAX3421E...\n");
	MAX3421E_init();
	xil_printf("initializing USB...\n");
	USB_init();

	BOOL mouse_strobe = 0;
	BOOL gamepad_strobe = 0;
	while (1) {
		xil_printf("."); //A tick here means one loop through the USB main handler
		MAX3421E_Task();
		USB_Task();
		if (GetUsbTaskState() == USB_STATE_RUNNING) {
			if (!runningdebugflag) {
				runningdebugflag = 1;
				device = GetDriverandReport();
			} else if (device == 1) {
				//run keyboard debug polling
				rcode = kbdPoll(&kbdbuf);
				if (rcode == hrNAK) {
					continue; //NAK means no new data
				} else if (rcode) {
					xil_printf("Rcode: ");
					xil_printf("%x \n", rcode);
					continue;
				}
				xil_printf("keycodes: ");
				for (int i = 0; i < 6; i++) {
					xil_printf("%x ", kbdbuf.keycode[i]);
				}
				//Outputs the first 4 keycodes using the USB GPIO channel 1
				printHex (kbdbuf.keycode[0] + (kbdbuf.keycode[1]<<8) + (kbdbuf.keycode[2]<<16) + (0<<24), 1);
				//Modify to output the last 2 keycodes on channel 2.
				xil_printf("\n");
			}

			else if (device == 2) {
				rcode = mousePoll(&buf);
				if (rcode == hrNAK) {
					//NAK means no new data
					continue;
				} else if (rcode) {
					xil_printf("Rcode: ");
					xil_printf("%x \n", rcode);
					continue;
				}

				xil_printf("X displacement: ");
				xil_printf("%d ", (signed char) buf.Xdispl);
				xil_printf("Y displacement: ");
				xil_printf("%d ", (signed char) buf.Ydispl);
				xil_printf("Buttons: ");
				xil_printf("%x\n", buf.button);
				if (mouse_strobe)
					mouse_strobe = 0;
				else
					mouse_strobe = 1;
				printHex (buf.Xdispl + (buf.Ydispl<<8) + (buf.button<<16) + (1<<24) + (mouse_strobe<<25), 1);
			}

			else if (device == 4) {
				// Gamepad shi
				rcode = gamepadPoll(&gamepadbuf);
				if (rcode == hrNAK) {
					continue;
				} else if (rcode) {
					xil_printf("Rcode: ");
					xil_printf("%x \n", rcode);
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
				u8 circle = (gamepadbuf.buf[8] & 0x40) ? 1 : 0;
				if (circle && !prev_circle) {
					spatial_bin_clear();
					char_x = 0; char_y = 0; char_z = -7168;
					water_radius = 0x0500; water_target = 0x0500;
					orb_r = 96; relic_en = 1; relic_unlocked = 0; relic_homing = 0; arc_active = 0; z1_state = 0; slow_mo_ticks = 0;
					relic_x = 0; relic_y = 0x0300; relic_z = 0x2000;
					char_vy_fp = 0; air_ticks = 0;
					char_yaw = 0; char_yaw_fp = 0; char_speed = 0;
					cam_yaw = 0; cam_yaw_fp = 0; cam_pitch = 0; cam_pitch_fp = 0; cam_roll = 0; roll_smooth = 0;
					cam_y_fp = 64 << 4;
					cam_recenter = 0; cam_idle_ticks = 0;
					mon_rise = 0; mon_wet = 0;
					fish_x = 0; fish_z = 9216; fish_yaw = 0; fish_lfsr = 0xACE1u; fish_wander = 0; fish_off_r = 640; fish_retime = 24; fish_wdiv = 3; fish_svx = 0; fish_svy = 0;
				}
				prev_circle = circle;

				u8 phys_div_lim = (slow_mo_ticks > 0) ? 28 : 16;
				static u8 phys_div = 0;
				if (++phys_div < phys_div_lim) continue;
				phys_div = 0;
				if (slow_mo_ticks > 0) slow_mo_ticks--;

				// D-Pad Up = animation toggle, D-Pad Down = debug view mode
				u8 dpad = gamepadbuf.buf[8] & 0x0F;
				u8 dpad_up = (dpad == 0) ? 1 : 0;
				u8 dpad_down = (dpad == 4) ? 1 : 0;
				if (dpad_up && !prev_dpad_up) anim_en ^= 1;
				if (dpad_down && !prev_dpad_down) debug_view_mode = (debug_view_mode + 1) % 3;
				prev_dpad_up = dpad_up;
				prev_dpad_down = dpad_down;
				if (anim_en) {
					if (++anim_div >= 3) {
						anim_div = 0;
						anim_phase = (anim_phase + 1) & 0xFF;
					}
				}

				// Physics integrator (~60 Hz update loop)
				s16 left_stick_x = (s16)(gamepadbuf.buf[1] - 0x80);
				s16 left_stick_y = (s16)(gamepadbuf.buf[2] - 0x80);
				
				u8 in_water = (char_z > 4352 && (abs((int16_t)char_x) < water_radius) && (abs((int16_t)(char_z - 9216)) < water_radius)) ? 1 : 0;
				u8 tri_btn = (gamepadbuf.buf[8] & 0x80) ? 1 : 0;   // Triangle = nitro
				static u16 nitro_meter = 1020;
				static u8 nitro_lockout = 0;
				if (nitro_meter >= 510) nitro_lockout = 0;
				u8 nitro_active = (tri_btn && !nitro_lockout && nitro_meter > 0) ? 1 : 0;
				if (nitro_active) {
					if (nitro_meter > 3) nitro_meter -= 3;
					else { nitro_meter = 0; nitro_lockout = 1; }
				} else {
					if (nitro_meter < 988) nitro_meter += 32;
					else nitro_meter = 1020;
				}
				s32 prev_char_x = char_x;
				s32 prev_char_z = char_z;
				s16 max_spd = (in_water ? 210 : 160) + (nitro_active ? 96 : 0);

				u8 turning = (left_stick_x > 20 || left_stick_x < -20) ? 1 : 0;
				u8 carve_boost = 0;

				if (left_stick_y < -12) {
					s16 spd_target = ((-left_stick_y) * max_spd) >> 7;
					if (spd_target > max_spd) spd_target = max_spd;
					if (char_speed < spd_target) char_speed += 2;
					if (char_speed > max_spd) char_speed = max_spd;
				} else if (left_stick_y > 12) {
					if (char_speed > 0 && turning) {
						// Sharp carving turn: bleed speed slightly, never stop
						if (char_speed > 44) char_speed -= 2;
						carve_boost = 1;
					} else if (char_speed > 0) {
						// Straight brake down to rest
						if (char_speed > 4) char_speed -= 4;
						else char_speed = 0;
					} else {
						// Reverse only from rest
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

				if (char_speed != 0) {
					s32 move_spd = (!grounded && char_speed > 0) ? (char_speed + (char_speed >> 1)) : char_speed;
					if (nitro_active && move_spd > 0) move_spd += (move_spd >> 1);
					char_x += (move_spd * lut_sin((uint8_t)char_yaw)) >> 13;
					char_z += (move_spd * lut_cos((uint8_t)char_yaw)) >> 13;
				}
				
				// Ground collision and carving physics
				static s32 ground_y = 0;
				static s16 gx = 0, gz = 0; // Ground slope gradients
				
				// Evaluate ground height and slope at character position
				ground_y = eval_ground_y((int16_t)char_x, (int16_t)char_z, anim_phase, water_radius, &gx, &gz);

				// Rising monument ramp surface + solid side-wall collision when sticking out of ground
				u8 on_mon_ramp = 0;
				if (abs((int16_t)char_x) < 288 && abs((int16_t)(char_z - 7680)) < 416) {
					s32 mon_top = (-304 + ((s32)mon_rise << 1)) + 128 + (((char_z - 7680) * (s32)(mon_rise >> 1)) >> 8);
					if (mon_top > ground_y) {
						if (char_y >= mon_top - 48) {
							ground_y = mon_top;
							on_mon_ramp = 1;
						} else if (mon_top > ground_y + 24) {
							s32 mpen_x = 288 - abs((int16_t)char_x);
							s32 mpen_z = 416 - abs((int16_t)(char_z - 7680));
							if (mpen_z <= mpen_x) {
								char_z = (char_z < 7680) ? (7680 - 416) : (7680 + 416);
							} else {
								char_x = (char_x < 0) ? -288 : 288;
							}
						}
					}
				}
				if (char_y < 1024 && abs((int16_t)(char_z - 8192)) < 160) {
					s32 pdx = abs((int16_t)char_x) - 480;
					if (pdx > -140 && pdx < 140) {
						s32 pen_x = 140 - abs((int16_t)pdx);
						s32 pen_z = 160 - abs((int16_t)(char_z - 8192));
						if (pen_z <= pen_x) {
							char_z = (char_z < 8192) ? (8192 - 160) : (8192 + 160);
						} else {
							s32 sgn = (char_x < 0) ? -1 : 1;
							char_x = sgn * ((pdx < 0) ? (480 - 140) : (480 + 140));
						}
					}
				}
				
				if (char_speed > 16) {
					char_x -= (gx >> 7);
					char_z -= (gz >> 7);
				}
				
				// Gentle FOV ramp in water
				if (in_water) {
					fov_scale = 128 + ((fov_scale - 128) * 7) / 8;
				}
				
				// Vertical hover spring-damper above ground_y + hover height when grounded
				static s32 hover_height = 56;
				s32 target_y = ground_y + hover_height;
				u8 cross = (gamepadbuf.buf[8] & 0x20) ? 1 : 0;

				if (shockwave_r > 0) {
					shockwave_r += 12;
					if (shockwave_r > 768) shockwave_r = 0;
				}

				s16 fwd_slope = (s16)(((s32)gx * lut_sin((uint8_t)char_yaw) + (s32)gz * lut_cos((uint8_t)char_yaw)) >> 8);
				s16 slope_mag = (s16)(abs((int)gx) + abs((int)gz));
				static u8 prev_wall_ride = 0;
				u8 wall_ride = (grounded && slope_mag > 64 && char_speed > 32) ? 1 : 0;
				static u8 big_jump = 0;
				static u8 climb_ticks=0, hang_ticks=0, perfect_jump=0, echo_fired=0;
				if (fwd_slope > 8) climb_ticks = 6; else if (climb_ticks) climb_ticks--;
				u8 at_crest = (fwd_slope <= 4) && (climb_ticks != 0);
				u8 l2_held = (gamepadbuf.buf[5] > 0x40) ? 1 : 0;
				u8 on_launch = (last_on_feature || on_mon_ramp) ? 1 : 0;
				u8 perfect = on_launch && (at_crest || wall_ride || (l2_held && mon_rise > 160));

				if (grounded) {
					if (cross && !prev_cross) {
						grounded = 0;
						if (perfect) {
							char_vy_fp = 18 << 4;
							big_jump = 1;
							perfect_jump = 1;
							echo_fired = 0;
							hang_ticks = 0;
						} else if (on_launch && fwd_slope > 16 && char_speed >= (max_spd - 16)) {
							char_vy_fp = 14 << 4;
							big_jump = 1;
							perfect_jump = 0;
						} else {
							char_vy_fp = 8 << 4;
							big_jump = 0;
							perfect_jump = 0;
						}
						air_ticks = 0;
					} else if (prev_wall_ride && !wall_ride && char_y > target_y + 16) {
						grounded = 0; char_vy_fp = 96 + (char_speed >> 2); big_jump = 0; air_ticks = 0; perfect_jump = 1; echo_fired = 0; hang_ticks = 0;
					} else if (char_y - target_y > (wall_ride ? 160 : 48)) {
						// Drop off sharp edge naturally without jumping upward
						grounded = 0;
						char_vy_fp = 0;
						big_jump = 0;
						air_ticks = 0;
					} else {
						char_y = target_y;
						char_vy_fp = 0;
						big_jump = 0;
						air_ticks = 0;
					}
				} else {
					// Gentle low-gravity glide (more horizontal distance than vertical height)
					if (perfect_jump && !echo_fired && char_vy_fp > 0) {
						/* rising */
					} else if (perfect_jump && !echo_fired && char_vy_fp <= 0) {
						echo_fired = 1;
						hang_ticks = 24;
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
					}
					s32 grav;
					if (hang_ticks != 0) {
						hang_ticks--;
						grav = 1;
					} else {
						grav = (big_jump && char_vy_fp < 0) ? 1 : (big_jump ? 2 : 3);
					}
					char_vy_fp -= grav;
					char_y += (char_vy_fp >> 4);
					air_ticks++;
					if (char_y <= target_y) {
						last_fall_vy = (char_vy_fp < 0) ? (-char_vy_fp) : 48;
						grounded = 1;
						char_y = target_y;
						char_vy_fp = 0;
						if (air_ticks >= 18) {
							land_x = char_x;
							land_z = char_z;
							shockwave_r = 32;
						}
						big_jump = 0;
						perfect_jump = 0;
						echo_fired = 0;
						hang_ticks = 0;
						air_ticks = 0;
					}
				}
				prev_cross = cross;
				prev_wall_ride = wall_ride;
				flags = (u32)wall_ride | ((u32)nitro_active << 1) | ((u32)perfect_jump << 2)
				      | ((u32)grounded << 3);

				// Unclimbable Zone 0 basin walls (no teleporting from outside Zone 0)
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
				
				if (l2_down) {
					if (mon_rise < 253) mon_rise += 2;
					else mon_rise = 255;
					if (mon_wet < 245) mon_wet += 8;
					else mon_wet = 255;
				} else {
					if (mon_wet > 2) mon_wet -= 2;
					else mon_wet = 0;
				}
				prev_l2_down = l2_down;
				
				if (r2_btn && !prev_r2_down) {
					u16 x = (u16)(char_x + ((384 * lut_sin((uint8_t)char_yaw)) >> 8));
					u16 y = (u16)char_y;
					u16 z = (u16)(char_z + ((384 * lut_cos((uint8_t)char_yaw)) >> 8));
					u8 id = next_prim_id++ & 63;
					write_prim(id, 1, 0, 0, 0x00C0, x, y, z);
					register_prim_bins(id, x, y, z, 0x00C0);
					shadow[id].en = 1;
					shadow[id].x = (s16)x;
					shadow[id].y = (s16)y;
					shadow[id].z = (s16)z;
					shadow[id].r = 0x00C0;
				}
				prev_r2_down = r2_btn;
				
				u8 r3 = (gamepadbuf.buf[9] & 0x80) ? 1 : 0;
				if (r3 && !prev_r3) {
					cam_recenter = 1;
				}
				prev_r3 = r3;

				s16 right_stick_x = (s16)(gamepadbuf.buf[3] - 0x80);
				s16 right_stick_y = (s16)(gamepadbuf.buf[4] - 0x80);
				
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
				} else if (cam_recenter) {
					s8 yaw_diff = (s8)((uint8_t)char_yaw - (uint8_t)cam_yaw);
					if (yaw_diff >= -1 && yaw_diff <= 1) {
						cam_recenter = 0;
					} else {
						cam_yaw_fp = (cam_yaw_fp + (((s16)yaw_diff << 4) >> 5)) & 0xFFF;
						cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
					}
				} else {
					if (cam_idle_ticks < 1000) cam_idle_ticks++;
					if (cam_idle_ticks > 90 && char_speed > 20) {
						s8 yaw_diff = (s8)((uint8_t)char_yaw - (uint8_t)cam_yaw);
						cam_yaw_fp = (cam_yaw_fp + (((s16)yaw_diff << 4) >> 7)) & 0xFFF;
						cam_yaw = (cam_yaw_fp >> 4) & 0xFF;
					}
				}
				
				// Derive cam_pitch and cam_roll from 10-bit fixed point values
				cam_pitch = cam_pitch_fp >> 2;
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
					// When grounded: target_pitch = ((gx * fx + gz * fz) >> 9), target_roll = ((gx * rx + gz * rz) >> 9)
					target_pitch = ((gx * fx + gz * fz) >> 9);
					target_roll = ((gx * rx + gz * rz) >> 9);
					// Clamp to [-48, 48]
					if (target_pitch > 48) target_pitch = 48;
					if (target_pitch < -48) target_pitch = -48;
					if (target_roll > 48) target_roll = 48;
					if (target_roll < -48) target_roll = -48;
				} else {
					// When airborne: target_pitch = 12 (slight nose-up), target_roll = 0
					target_pitch = 12;
					target_roll = 0;
				}
				
				// Low-pass smooth: char_pitch += (target_pitch - char_pitch) >> 2; char_roll += (target_roll - char_roll) >> 2;
				char_pitch += (target_pitch - char_pitch) >> 2;
				char_roll += (target_roll - char_roll) >> 2;
				
				// Terrain-banked camera roll (sideways dune slope relative to board, slowly smoothed)
				s16 side_slope = (s16)(((s32)gx * lut_cos((uint8_t)char_yaw) - (s32)gz * lut_sin((uint8_t)char_yaw)) >> 8);
				s16 target_roll_cam = side_slope >> 1;
				if (target_roll_cam > 3 * 16) target_roll_cam = 3 * 16;
				if (target_roll_cam < -3 * 16) target_roll_cam = -3 * 16;
				roll_smooth += (target_roll_cam - roll_smooth) >> 5;
				cam_roll_fp = roll_smooth;
				cam_roll = roll_smooth >> 4;
				
				s32 cam_dist = 640;
				u8 cy0 = (uint8_t)cam_yaw;
				u8 cy1 = (uint8_t)(cy0 + 1);
				s32 cyf = (s32)(cam_yaw_fp & 0xF);
				s32 cam_sin = lut_sin(cy0) + (((lut_sin(cy1) - lut_sin(cy0)) * cyf) >> 4);
				s32 cam_cos = lut_cos(cy0) + (((lut_cos(cy1) - lut_cos(cy0)) * cyf) >> 4);
				s32 cam_offset_x = (cam_dist * cam_sin) >> 8;
				s32 cam_offset_z = (cam_dist * cam_cos) >> 8;
				
				origin_x = char_x - cam_offset_x;
				origin_z = char_z - cam_offset_z;
				s32 cam_y_target = char_y + 320;
				int16_t ground_height = eval_ground_y((int16_t)origin_x, (int16_t)origin_z, anim_phase, water_radius, NULL, NULL);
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
				u8 char_in_pond = (char_z > 4352 && (cmx + (cmn >> 1)) < (s32)water_radius) ? 1 : 0;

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
					if ((fmx + (fmn >> 1)) > ((s32)water_radius - 256) || fish_z < 4608) {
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
					u8 orb_touch = (orb_r > 0 && abs((int16_t)char_x) < 240 && abs((int16_t)(char_z - 8192)) < 240 && char_y > 400) ? 1 : 0;
					if (z1_state == 0 && char_z >= 7200 && char_z <= 7900 && abs((int16_t)char_x) < 384) {
						z1_state = 1;
						slow_mo_ticks = 45;
					} else if (z1_state == 1 && l2_btn && mon_rise > 120) {
						z1_state = 2;
						slow_mo_ticks = 0;
					}
					if (orb_r > 0 && (orb_touch || (z1_state == 2 && !grounded && char_vy_fp <= 0 && char_z > 7680))) {
						orb_r = 0;
						water_target = 0x3200;
						relic_homing = 1;
						relic_unlocked = 1;
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
						z1_state = 3;
						slow_mo_ticks = 35;
					}
					if (z1_state == 3 && (grounded || r2_btn)) {
						if (grounded) z1_state = 4;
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
					if (relic_unlocked && !grounded && char_vy_fp < 0 && r2_btn) {
						arc_active = 1;
					} else if (grounded && arc_active) {
						s16 drop_boost = (last_fall_vy > 0) ? last_fall_vy : 48;
						char_speed += (drop_boost >> 1) + 48;
						if (char_speed > 255) char_speed = 255;
						flags |= 0x0002;
						land_x = char_x;
						land_z = char_z;
						shockwave_r = 32;
						arc_active = 0;
					} else if (grounded) {
						arc_active = 0;
					}
				}

				// Send physics registers once per 60 Hz tick
				phys_send_frame();
			}
		} else if (GetUsbTaskState() == USB_STATE_ERROR) {
			if (!errorflag) {
				errorflag = 1;
				xil_printf("USB Error State\n");
				//print out string descriptor here
			}
		} else //not in USB running state
		{

			xil_printf("USB task state: ");
			xil_printf("%x\n", GetUsbTaskState());
			if (runningdebugflag) {	//previously running, reset USB hardware just to clear out any funky state, HS/FS etc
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
