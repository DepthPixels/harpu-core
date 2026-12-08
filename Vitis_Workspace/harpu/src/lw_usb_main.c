#include <stdio.h>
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

static XGpio Gpio_hex;
static XGpio prim_data_gpio;
static XGpio prim_ctrl_gpio;
static volatile u32 *bin_ram = (volatile u32 *)XPAR_AXI_BRAM_CTRL_BIN_S_AXI_BASEADDR;
static struct { u8 en; } shadow[64];
static u8 next_prim_id;
static u16 test_stamp_idx;
static u8 wr_strobe;
static u8 r2_down;
static u8 prev_r2_down;
static u8 prev_circle;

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
				u8 r2_analog = gamepadbuf.buf[6];
				u8 circle = (gamepadbuf.buf[8] & 0x40) ? 1 : 0;
				if (r2_analog > 0x40) r2_down = 1;
				else if (r2_analog < 0x18) r2_down = 0;
				if (r2_down && !prev_r2_down) {
					u16 x = (u16)(0xFF00 + (test_stamp_idx % 5) * 0x0080);
					u8 id = next_prim_id++ & 63;
					write_prim(id, 1, 0, 0, 0x00C0, x, 0x0040, 0x0680);
					register_prim_bins(id, x, 0x0040, 0x0680, 0x00C0);
					test_stamp_idx++;
				}
				if (circle && !prev_circle) spatial_bin_clear();
				prev_r2_down = r2_down;
				prev_circle = circle;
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
