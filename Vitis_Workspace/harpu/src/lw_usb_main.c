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
#define TROCH_K_DUNE1 48
#define TROCH_K_DUNE2 32
#define TROCH_K_SWELL1 56
#define TROCH_K_SWELL2 40

static int16_t troch(int16_t s, int16_t c, int k) {
    return (int16_t)(s + ((((int32_t)s * c) >> 13) * k) >> 2);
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
static s32 char_x, char_y, char_z;  // Character position (Q8.8 fixed point)
static s16 char_yaw;                 // Character yaw (Q8.8 fixed point)
static s16 char_speed;          // Character speed (Q8.8 fixed point)
static s32 origin_x, origin_y, origin_z;  // Camera origin (Q8.8 fixed point)
static s16 cam_yaw, cam_pitch, cam_roll;  // Camera angles (Q8.8 fixed point)
static s8 char_pitch = 0, char_roll = 0;  // Surface-aligned board tilt (signed 8-bit)
static u16 fov_scale;               // Field of view scale
static u8 mon_rise, mon_wet;             // Monitor parameters
static s32 land_x, land_z;        // Landing position (Q8.8 fixed point)
static u16 shockwave_r = 0, water_radius = 0x0400; // Shockwave and water radius
static u16 anim_phase;                // Animation phase
static u32 flags;                          // Flags
static u8 gates_cleared;             // Gates cleared
static u8 debug_view_mode;              // Debug view mode
static s32 fish_x = 0, fish_z = 256;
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
    phys_write_reg(0, ((u32)(u16)char_x << 16) | (u16)char_z);
    phys_write_reg(1, ((u32)(u16)char_y << 16) | ((u32)(u8)char_yaw << 8) | (u8)char_speed);
    phys_write_reg(2, ((u32)(u16)origin_x << 16) | (u16)origin_z);
    phys_write_reg(3, ((u32)(u16)origin_y << 16) | ((u32)(u8)cam_yaw << 8) | (u8)cam_pitch);
    phys_write_reg(4, ((u32)(u8)cam_roll << 24) | ((u32)(u8)fov_scale << 16) | ((u32)mon_rise << 8) | mon_wet);
    phys_write_reg(5, ((u32)(u16)land_x << 16) | (u16)land_z);
    phys_write_reg(6, ((u32)shockwave_r << 16) | water_radius);
    phys_write_reg(7, ((u32)(flags & 0xFFFF) << 16) | ((u32)(gates_cleared & 0xF) << 10) | ((u32)(debug_view_mode & 0x3) << 8) | (u8)anim_phase);
    // Write 10-bit fixed point values for char_pitch and char_roll
    phys_write_reg(8, ((u32)((fish_yaw >> 4) & 0xF) << 28) | (((u32)(cam_yaw_fp & 0xF)) << 24) | (((u32)(cam_roll_fp & 0xF)) << 20) | (((u32)(cam_pitch_fp & 3)) << 18) | (((u32)(u8)char_pitch) << 8) | (u8)char_roll);
    phys_write_reg(9, ((u32)(u16)fish_x << 16) | (u16)fish_z);
}

static int16_t eval_ground_y(int16_t x, int16_t z, uint8_t anim_phase, int16_t water_radius, int16_t *out_gx, int16_t *out_gz) {
    int16_t ax = (x < 0) ? -x : x;
    int16_t az = (z < 0) ? -z : z;
    int16_t mx = (ax > az) ? ax : az;
    int16_t mn = (ax < az) ? ax : az;
    int16_t world_r = mx + (mn >> 1);
    int16_t depth = water_radius - world_r;
    int16_t wave_blend = (depth <= 0) ? 0 : (depth >= 512) ? 255 : (depth >> 1);

    uint8_t theta1   = (uint8_t)((x >> 3) + (z >> 4));
    uint8_t theta2   = (uint8_t)((z >> 2) - (x >> 3) - anim_phase);
    uint8_t theta_d2 = (uint8_t)((z >> 4) - (x >> 3));
    uint8_t theta3 = (uint8_t)((x >> 2) + (z >> 3) + ((anim_phase & 0x7F) << 1));

    int16_t s1  = lut_sin(theta1);
    int16_t s2  = lut_sin(theta2);
    int16_t sd2 = lut_sin(theta_d2);
    int16_t s3 = lut_sin(theta3);
    int16_t c1 = lut_cos(theta1);
    int16_t cd2 = lut_cos(theta_d2);
    int16_t c2 = lut_cos(theta2);
    int16_t c3 = lut_cos(theta3);

    int16_t d1 = troch(s1, c1, TROCH_K_DUNE1);
    int16_t d2 = troch(sd2, cd2, TROCH_K_DUNE2);
    int16_t s2t = troch(s2, c2, TROCH_K_SWELL1);
    int16_t s3t = troch(s3, c3, TROCH_K_SWELL2);
    int16_t swell_sum = s2t + ((s2t > 0) ? (s2t >> 2) : 0) + (s3t >> 1);
    int16_t wave_h = (int16_t)(((int32_t)swell_sum * (int32_t)wave_blend) >> 10);
    int16_t ground_y = -256 + (d1 >> 1) + (d2 >> 2) + wave_h;

    if (out_gx) {
        *out_gx = (lut_cos(theta1) >> 2) - (lut_cos(theta_d2) >> 3);
    }
    if (out_gz) {
        *out_gz = (lut_cos(theta1) >> 3) + (lut_cos(theta_d2) >> 3);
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
					char_x = 0; char_y = 0; char_z = 0;
					char_vy_fp = 0; air_ticks = 0;
					char_yaw = 0; char_yaw_fp = 0; char_speed = 0;
					cam_yaw = 0; cam_yaw_fp = 0; cam_pitch = 0; cam_pitch_fp = 0; cam_roll = 0; roll_smooth = 0;
					cam_y_fp = 64 << 4;
					cam_recenter = 0; cam_idle_ticks = 0;
					mon_rise = 0; mon_wet = 0;
					fish_x = 0; fish_z = 256; fish_yaw = 0; fish_lfsr = 0xACE1u; fish_wander = 0; fish_off_r = 640; fish_retime = 24; fish_wdiv = 3; fish_svx = 0; fish_svy = 0;
				}
				prev_circle = circle;

				static u8 phys_div = 0;
				if (++phys_div < 16) continue;
				phys_div = 0;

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
				
				u8 in_water = ((abs((int16_t)char_x) < water_radius) && (abs((int16_t)char_z) < water_radius)) ? 1 : 0;
				u8 tri_btn = (gamepadbuf.buf[8] & 0x80) ? 1 : 0;   // Triangle = nitro
				static u8 nitro_meter = 255;
				u8 nitro_active = (tri_btn && nitro_meter > 0) ? 1 : 0;
				if (nitro_active) { nitro_meter = (nitro_meter >= 3) ? (nitro_meter - 3) : 0; }
				else { if (nitro_meter < 255) nitro_meter += 1; }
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
					char_x += (move_spd * lut_sin((uint8_t)char_yaw)) >> 13;
					char_z += (move_spd * lut_cos((uint8_t)char_yaw)) >> 13;
				}
				
				// Ground collision and carving physics
				static s32 ground_y = 0;
				static s16 gx = 0, gz = 0; // Ground slope gradients
				
				// Evaluate ground height and slope at character position
				ground_y = eval_ground_y((int16_t)char_x, (int16_t)char_z, anim_phase, water_radius, &gx, &gz);

				// Rising monument ramp surface + solid side-wall collision when sticking out of ground
				if (abs((int16_t)char_x) < 288 && abs((int16_t)(char_z - 896)) < 416) {
					s32 mon_top = (-304 + ((s32)mon_rise << 1)) + 128 + (((char_z - 896) * (s32)(mon_rise >> 1)) >> 8);
					if (mon_top > ground_y) {
						if (char_y >= mon_top - 48) {
							ground_y = mon_top;
						} else if (mon_top > ground_y + 24) {
							s32 mpen_x = 288 - abs((int16_t)char_x);
							s32 mpen_z = 416 - abs((int16_t)(char_z - 896));
							if (mpen_z <= mpen_x) {
								char_z = (char_z < 896) ? (896 - 416) : (896 + 416);
							} else {
								char_x = (char_x < 0) ? -288 : 288;
							}
						}
					}
				}
				
				if (char_speed > 16) {
					char_x -= (gx >> 6);
					char_z -= (gz >> 6);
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

				if (grounded) {
					if (cross && !prev_cross) {
						grounded = 0;
						if (fwd_slope > 16 && char_speed >= (max_spd - 16)) {
							// Low, long floaty crest glide
							char_vy_fp = 14 << 4;
							big_jump = 1;
						} else {
							// Short regular surf hop
							char_vy_fp = 10 << 4;
							big_jump = 0;
						}
						air_ticks = 0;
					} else if (prev_wall_ride && !wall_ride && char_y > target_y + 16) {
						grounded = 0; char_vy_fp = 96 + (char_speed >> 2); big_jump = 0; air_ticks = 0;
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
					char_vy_fp -= (big_jump && char_vy_fp < 0) ? 1 : (big_jump ? 2 : 3);
					char_y += (char_vy_fp >> 4);
					air_ticks++;
					if (char_y <= target_y) {
						grounded = 1;
						char_y = target_y;
						char_vy_fp = 0;
						if (air_ticks >= 18) {
							land_x = char_x;
							land_z = char_z;
							shockwave_r = 32;
						}
						big_jump = 0;
						air_ticks = 0;
					}
				}
				prev_cross = cross;
				prev_wall_ride = wall_ride;
				flags = (u32)wall_ride | ((u32)nitro_active << 1);

				// Blocking sandstone obelisk AABB collision (x=0, z=0x0680=1664, hx=384, hz=128)
				if (abs((int16_t)char_x) < 416 && abs((int16_t)(char_z - 1664)) < 160 && char_y < 320) {
					u8 carved_pass = 0;
					for (int ci = 0; ci < 64; ci++) {
						if (shadow[ci].en) {
							s32 cdx = char_x - shadow[ci].x;
							s32 cdy = char_y - shadow[ci].y;
							s32 cdz = char_z - shadow[ci].z;
							s32 cr = (s32)shadow[ci].r + 32;
							if (abs((int)cdx) < cr && abs((int)cdy) < cr && abs((int)cdz) < cr) {
								carved_pass = 1;
								break;
							}
						}
					}
					if (!carved_pass) {
						s32 pen_x = 416 - abs((int16_t)char_x);
						s32 pen_z = 160 - abs((int16_t)(char_z - 1664));
						if (pen_z <= pen_x) {
							char_z = (char_z < 1664) ? (1664 - 160) : (1664 + 160);
						} else {
							char_x = (char_x < 0) ? -416 : 416;
						}
					}
				}
				
				if (char_x < -6144) char_x = -6144;
				if (char_x >  6144) char_x =  6144;
				if (char_z < -6144) char_z = -6144;
				if (char_z >  6144) char_z =  6144;
				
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
				s32 caz = (char_z < 0) ? -char_z : char_z;
				s32 cmx = (cax > caz) ? cax : caz;
				s32 cmn = (cax < caz) ? cax : caz;
				u8 char_in_pond = ((cmx + (cmn >> 1)) < (s32)water_radius) ? 1 : 0;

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
					s32 faz = (fish_z < 0) ? -fish_z : fish_z;
					s32 fmx = (fax > faz) ? fax : faz;
					s32 fmn = (fax < faz) ? fax : faz;
					if ((fmx + (fmn >> 1)) > ((s32)water_radius - 256)) {
						s32 txx = -fish_x;
						s32 tzz = -fish_z;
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
