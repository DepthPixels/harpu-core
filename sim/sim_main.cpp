#include <iostream>
#include <iomanip>
#include <fstream>
#include <string>
#include <cstring>
#include <vector>
#include <cstdint>
#include <chrono>
#include <algorithm>

#if defined(__has_include)
  #if __has_include(<SDL2/SDL.h>)
    #include <SDL2/SDL.h>
  #else
    #include <SDL.h>
  #endif
#else
  #include <SDL2/SDL.h>
#endif

#include "Vsim_top.h"
#include "verilated.h"

// Required by Verilator for simulation time tracking
static uint64_t main_time = 0;
double sc_time_stamp() {
    return (double)main_time;
}

// Screen specifications (identical to Urbana hardware)
static const int FB_WIDTH   = 320;
static const int FB_HEIGHT  = 240;
static const int WIN_WIDTH  = 640;
static const int WIN_HEIGHT = 480;

// USB HID Keycodes matching MicroBlaze firmware
enum USB_HID_Keycode {
    KEY_NONE  = 0x00,
    KEY_A     = 0x04,
    KEY_D     = 0x07,
    KEY_E     = 0x08,
    KEY_F     = 0x09,
    KEY_Q     = 0x14,
    KEY_R     = 0x15,
    KEY_S     = 0x16,
    KEY_W     = 0x1A,
    KEY_SPACE = 0x2C
};

static uint8_t translate_sdl_key(SDL_Keycode key) {
    switch (key) {
        case SDLK_w:      return KEY_W;
        case SDLK_s:      return KEY_S;
        case SDLK_a:      return KEY_A;
        case SDLK_d:      return KEY_D;
        case SDLK_e:      return KEY_E;
        case SDLK_q:      return KEY_Q;
        case SDLK_r:      return KEY_R;
        case SDLK_f:      return KEY_F;
        case SDLK_SPACE:  return KEY_SPACE;
        default:          return KEY_NONE;
    }
}

static uint8_t axis_to_u8(int16_t val) {
    int shifted = ((int)val + 32768) >> 8;
    return (uint8_t)std::max(0, std::min(255, shifted));
}

static uint8_t trigger_to_u8(int16_t val) {
    int shifted = (int)val >> 7;
    return (uint8_t)std::max(0, std::min(255, shifted));
}

// Encode SDL D-Pad buttons into DualSense HID 4-bit hat value (0..7 clockwise from N, 8 = neutral)
static uint8_t encode_dpad(SDL_GameController* pad) {
    bool up    = SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_DPAD_UP);
    bool down  = SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_DPAD_DOWN);
    bool left  = SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_DPAD_LEFT);
    bool right = SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_DPAD_RIGHT);

    if (up && right)   return 1;
    if (up && left)    return 7;
    if (down && right) return 3;
    if (down && left)  return 5;
    if (up)            return 0;
    if (right)         return 2;
    if (down)          return 4;
    if (left)          return 6;
    return 8;
}

// Pack DualSense state into exact 64-bit usb_data_in format expected by carve_controller.sv
static uint64_t pack_gamepad_packet(SDL_GameController* pad, uint8_t strobe) {
    uint8_t lx = axis_to_u8(SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_LEFTX));
    uint8_t ly = axis_to_u8(SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_LEFTY));
    uint8_t rx = axis_to_u8(SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_RIGHTX));
    uint8_t ry = axis_to_u8(SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_RIGHTY));

    uint32_t stick_word = ((uint32_t)ry << 24) |
                          ((uint32_t)rx << 16) |
                          ((uint32_t)ly << 8)  |
                          ((uint32_t)lx);

    uint8_t lt   = trigger_to_u8(SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_TRIGGERLEFT));
    uint8_t rt   = trigger_to_u8(SDL_GameControllerGetAxis(pad, SDL_CONTROLLER_AXIS_TRIGGERRIGHT));
    uint8_t dpad = encode_dpad(pad) & 0x0F;

    uint32_t btn_word = ((uint32_t)lt) |
                        ((uint32_t)rt << 8) |
                        ((uint32_t)dpad << 16);

    // PS5 DualSense mapping via SDL_GameController (X=Square, A=Cross, B=Circle, Y=Triangle)
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_X))             btn_word |= (1u << 20); // Square
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_A))             btn_word |= (1u << 21); // Cross
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_B))             btn_word |= (1u << 22); // Circle
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_Y))             btn_word |= (1u << 23); // Triangle
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_LEFTSHOULDER))  btn_word |= (1u << 24); // L1
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_RIGHTSHOULDER)) btn_word |= (1u << 25); // R1
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_LEFTSTICK))     btn_word |= (1u << 26); // L3
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_RIGHTSTICK))    btn_word |= (1u << 27); // R3
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_BACK))          btn_word |= (1u << 28); // Share
    if (SDL_GameControllerGetButton(pad, SDL_CONTROLLER_BUTTON_START))         btn_word |= (1u << 29); // Options

    btn_word |= (1u << 30);                  // Is Gamepad = 1
    btn_word |= ((uint32_t)(strobe & 1) << 31); // Strobe

    return ((uint64_t)btn_word << 32) | (uint64_t)stick_word;
}

// Pack raw synthetic gamepad state for scripted headless testing
static uint64_t pack_gamepad_raw(
    uint8_t lx, uint8_t ly, uint8_t rx, uint8_t ry,
    uint8_t dpad, uint32_t btn_mask, uint8_t strobe, uint8_t l2 = 0
) {
    uint32_t stick_word = ((uint32_t)ry << 24) |
                          ((uint32_t)rx << 16) |
                          ((uint32_t)ly << 8)  |
                          ((uint32_t)lx);
    uint32_t btn_word = ((uint32_t)(dpad & 0x0F) << 16) |
                        (btn_mask & 0x3FF00000u) |
                        (1u << 30) |
                        ((uint32_t)(strobe & 1) << 31);
    btn_word |= (uint32_t)l2;
    return ((uint64_t)btn_word << 32) | (uint64_t)stick_word;
}

// Fast C++ bit-exact RGB565 2D bilinear upscaler for interactive SDL mode (<0.5 ms/frame)
static void render_fast_bilinear_640x480(const uint32_t* fb_pixels, uint32_t* out_640x480) {
    for (int y = 0; y < WIN_HEIGHT; ++y) {
        int ty0 = y >> 1;
        int ty1 = (ty0 + 1 < FB_HEIGHT) ? (ty0 + 1) : (FB_HEIGHT - 1);
        int odd_y = y & 1;
        const uint32_t* row0 = fb_pixels + ty0 * FB_WIDTH;
        const uint32_t* row1 = fb_pixels + ty1 * FB_WIDTH;
        uint32_t* dst = out_640x480 + y * WIN_WIDTH;

        for (int tx = 0; tx < FB_WIDTH; ++tx) {
            int tx1 = (tx + 1 < FB_WIDTH) ? (tx + 1) : (FB_WIDTH - 1);
            uint16_t p00 = (uint16_t)(row0[tx]  & 0xFFFFu);
            uint16_t p01 = (uint16_t)(row0[tx1] & 0xFFFFu);
            uint16_t p10 = (uint16_t)(row1[tx]  & 0xFFFFu);
            uint16_t p11 = (uint16_t)(row1[tx1] & 0xFFFFu);

            uint32_t r00 = (p00 >> 11) & 0x1Fu, g00 = (p00 >> 5) & 0x3Fu, b00 = p00 & 0x1Fu;
            uint32_t r01 = (p01 >> 11) & 0x1Fu, g01 = (p01 >> 5) & 0x3Fu, b01 = p01 & 0x1Fu;
            uint32_t r10 = (p10 >> 11) & 0x1Fu, g10 = (p10 >> 5) & 0x3Fu, b10 = p10 & 0x1Fu;
            uint32_t r11 = (p11 >> 11) & 0x1Fu, g11 = (p11 >> 5) & 0x3Fu, b11 = p11 & 0x1Fu;

            uint32_t re, ge, be, ro, go, bo;
            if (!odd_y) {
                re = r00; ge = g00; be = b00;
                ro = (r00 + r01) >> 1;
                go = (g00 + g01) >> 1;
                bo = (b00 + b01) >> 1;
            } else {
                re = (r00 + r10) >> 1;
                ge = (g00 + g10) >> 1;
                be = (b00 + b10) >> 1;
                ro = (r00 + r01 + r10 + r11 + 2) >> 2;
                go = (g00 + g01 + g10 + g11 + 2) >> 2;
                bo = (b00 + b01 + b10 + b11 + 2) >> 2;
            }

            dst[tx * 2]     = 0xFF000000u | (((re << 3) | (re >> 2)) << 16) | (((ge << 2) | (ge >> 4)) << 8) | ((be << 3) | (be >> 2));
            dst[tx * 2 + 1] = 0xFF000000u | (((ro << 3) | (ro >> 2)) << 16) | (((go << 2) | (go >> 4)) << 8) | ((bo << 3) | (bo >> 2));
        }
    }
}

// Run color_mapper clocked scanout over 640x480 (1-cycle BRAM read + 2D bilinear + RGB565->RGB888)
static void render_color_mapper_640x480(Vsim_top* top, const uint32_t* fb_pixels, uint32_t* out_640x480) {
    auto tick_pixel = [&](uint16_t next_dout) {
        top->pixel_clk = 1;
        top->eval();
        top->pixel_clk = 0;
        top->fb_dout_b = next_dout;
        top->eval();
    };

    // Pre-fetch pixel (0, 0) on end of V-blank / H-blank (drawY=524, drawX=799)
    top->drawY = 524;
    top->drawX = 799;
    top->eval();
    uint32_t addr = top->cm_addr_b;
    uint16_t next_dout = (addr < (uint32_t)(FB_WIDTH * FB_HEIGHT)) ? (uint16_t)(fb_pixels[addr] & 0xFFFFu) : 0;
    tick_pixel(next_dout);

    for (int y = 0; y < WIN_HEIGHT; ++y) {
        top->drawY = (uint16_t)y;
        for (int x = 0; x < WIN_WIDTH; ++x) {
            top->drawX = (uint16_t)x;
            top->eval();

            uint32_t r5 = top->cm_red   & 0x1Fu;
            uint32_t g6 = top->cm_green & 0x3Fu;
            uint32_t b5 = top->cm_blue  & 0x1Fu;
            uint32_t r8 = (r5 << 3) | (r5 >> 2);
            uint32_t g8 = (g6 << 2) | (g6 >> 4);
            uint32_t b8 = (b5 << 3) | (b5 >> 2);
            out_640x480[y * WIN_WIDTH + x] = 0xFF000000u | (r8 << 16) | (g8 << 8) | b8;

            addr = top->cm_addr_b;
            next_dout = (addr < (uint32_t)(FB_WIDTH * FB_HEIGHT)) ? (uint16_t)(fb_pixels[addr] & 0xFFFFu) : 0;
            tick_pixel(next_dout);
        }

        // H-blank end prefetch (drawX=799) for next scanline y+1
        top->drawX = 799;
        top->eval();
        addr = top->cm_addr_b;
        next_dout = (addr < (uint32_t)(FB_WIDTH * FB_HEIGHT)) ? (uint16_t)(fb_pixels[addr] & 0xFFFFu) : 0;
        tick_pixel(next_dout);
    }
}

static bool save_ppm(const std::string& path, const uint32_t* argb, int w, int h) {
    std::ofstream f(path, std::ios::binary);
    if (!f) return false;
    f << "P6\n" << w << " " << h << "\n255\n";
    std::vector<uint8_t> row(w * 3);
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            uint32_t p = argb[y * w + x];
            row[x * 3 + 0] = (uint8_t)((p >> 16) & 0xFF);
            row[x * 3 + 1] = (uint8_t)((p >> 8)  & 0xFF);
            row[x * 3 + 2] = (uint8_t)(p & 0xFF);
        }
        f.write(reinterpret_cast<const char*>(row.data()), row.size());
    }
    return true;
}

static uint64_t step_one_frame(Vsim_top* top, uint32_t* fb_pixels, uint64_t usb_pkt) {
    top->usb_data = usb_pkt;
    uint64_t cycles = 0;
    const uint64_t MAX_CYCLES = 5000000;
    while (cycles < MAX_CYCLES) {
        top->clk = 1;
        top->eval();
        if (top->fb_we) {
            uint32_t addr = top->fb_addr;
            if (addr < (uint32_t)(FB_WIDTH * FB_HEIGHT)) {
                fb_pixels[addr] = 0xFF000000u | (top->fb_din & 0x00FFFFFFu);
            }
        }
        bool done = top->frame_done;
        top->clk = 0;
    top->pixel_clk = 0;
        top->eval();
        cycles++;
        main_time += 2;
        if (done) break;
    }
    return cycles;
}

static int run_headless_suite(const std::string& out_dir) {
    std::cout << ">> Running HARPU headless visual verification -> " << out_dir << std::endl;
    Vsim_top* top = new Vsim_top;
    std::vector<uint32_t> fb_pixels(FB_WIDTH * FB_HEIGHT, 0xFF101820u);
    std::vector<uint32_t> out_pixels(WIN_WIDTH * WIN_HEIGHT, 0xFF000000u);

    top->clk = 0;
    top->pixel_clk = 0;
    top->reset = 1;
    top->usb_data = 0;
    top->drawX = 0;
    top->drawY = 0;
    top->fps_in = 0;
    top->hud_en = 1;
    top->fb_dout_b = 0;
    for (int i = 0; i < 10; ++i) {
        top->clk = !top->clk;
        top->pixel_clk = top->clk;
        top->eval();
    }
    top->reset = 0;

    uint8_t strobe = 0;
    auto neutral_pkt = [&]() {
        strobe ^= 1;
        return pack_gamepad_raw(128, 128, 128, 128, 8, 0, strobe);
    };
    auto press_dpad_left = [&]() {
        strobe ^= 1;
        step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 6, 0, strobe));
        step_one_frame(top, fb_pixels.data(), neutral_pkt());
    };
    auto capture = [&](const std::string& name, uint64_t cycles) {
        uint8_t hw_fps = (cycles > 0) ? (uint8_t)std::min<uint64_t>(255, 100000000ULL / cycles) : 0;
        top->fps_in = hw_fps;
        top->hud_en = 1;
        for (int i = 0; i < 6; ++i) {
            top->clk = 1; top->eval();
            top->clk = 0;
    top->pixel_clk = 0; top->eval();
        }
        render_color_mapper_640x480(top, fb_pixels.data(), out_pixels.data());
        std::string full_path = out_dir + "/" + name + ".ppm";
        bool ok = save_ppm(full_path, out_pixels.data(), WIN_WIDTH, WIN_HEIGHT);
        std::cout << "  [" << (ok ? "OK" : "FAIL") << "] " << full_path
                  << " | cycles=" << cycles << " hw_fps=" << (int)hw_fps
                  << " tool=" << (int)top->tool_shape
                  << " surf=" << (int)top->surface_mode
                  << " carve=(" << (int16_t)top->carve_x << "," << (int16_t)top->carve_y
                  << "," << (int16_t)top->carve_z << ") R=" << (int16_t)top->carve_radius
                  << " char=(" << (int16_t)top->char_x << "," << (int16_t)top->char_y
                  << "," << (int16_t)top->char_z << ") shock=" << (int16_t)top->shockwave_r
                  << std::endl;
    };

    // Frame 1: Default Sphere + HUD
    step_one_frame(top, fb_pixels.data(), neutral_pkt());
    uint64_t c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("01_sphere_hud", c);

    // Frame 2: Sharp Box (D-Pad Left -> tool_shape = 1)
    press_dpad_left();
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("02_box_default", c);

    // Frame 3: Box moved toward center/lower-right shadow region & larger radius
    for (int f = 0; f < 30; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 255, 255, 128, 8, 0, strobe));
    }
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("03_box_shadow_large", c);

    // Reset with Circle button (bit 22)
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, (1u << 22), strobe));
    step_one_frame(top, fb_pixels.data(), neutral_pkt());

    // Frame 4: Capsule (D-Pad Left x2 -> tool_shape = 2)
    press_dpad_left();
    press_dpad_left();
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("04_capsule_default", c);

    // Frame 5: Capsule larger radius + deeper Z
    for (int f = 0; f < 30; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(0, 255, 255, 0, 8, 0, strobe));
    }
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("05_capsule_large_deep", c);

    // Frame 6: Torus (D-Pad Left x1 -> tool_shape = 3)
    press_dpad_left();
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("06_torus_large_deep", c);

    // Surf physics settle: reset to origin (Circle = bit 22), let the surfer
    // fall from -0.5 onto the trochoidal wave surface, then capture the chase view
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, (1u << 22), strobe));
    for (int f = 0; f < 20; ++f) {
        strobe ^= 1;
        step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, 0, strobe));
    }
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("surf_settle", c);

    // Scenario nitro_fov: forward stick (ly=0) + Triangle (btn bit 23) held ~40 frames.
    // First 20 frames are forward-only, giving a same-position non-nitro FOV reference.
    for (int f = 0; f < 20; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 0, 128, 128, 0, 0, strobe));
    }
    capture("nitro_fov_base", c);
    for (int f = 0; f < 20; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 0, 128, 128, 0, 0x800000u, strobe));
    }
    capture("nitro_fov", c);

    // Scenario surf_run: forward stick only for 120 frames, captures at 40/80/120
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, (1u << 22), strobe));
    step_one_frame(top, fb_pixels.data(), neutral_pkt());
    for (int f = 1; f <= 120; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 0, 128, 128, 0, 0, strobe));
        if (f == 40 || f == 80 || f == 120) {
            char buf[64];
            std::snprintf(buf, sizeof(buf), "surf_run_%03d", f);
            capture(buf, c);
        }
    }

    // Scenario wall_run: high-speed dune-flank sweep exercising the surf-mode
    // wall-ride magnetism + lip snap-off path (slope_mag>64 && char_speed>32 ->
    // drop limit 48->160; slope exit with ground drop >16/tick -> upward kick
    // 96 + speed>>>2). Pattern: 4 cycles of [45 frames full forward + 25 frames
    // hard turn, alternating lx=255/0 with forward held]. The stick is never
    // neutral, so char_speed ramps +32/tick and stays >32 while the surfer
    // traverses trochoidal dune flanks. Captures at frames 45/90/135/180/225/270.
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, (1u << 22), strobe));
    for (int f = 0; f < 15; ++f) {
        strobe ^= 1;
        step_one_frame(top, fb_pixels.data(), neutral_pkt());
    }
    for (int cyc = 0; cyc < 4; ++cyc) {
        for (int f = 1; f <= 45; ++f) {
            strobe ^= 1;
            c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 0, 128, 128, 0, 0, strobe));
            int pf = cyc * 70 + f;
            if (pf == 45 || pf == 90 || pf == 135 || pf == 180 || pf == 225 || pf == 270) {
                char buf[64];
                std::snprintf(buf, sizeof(buf), "wall_run_%03d", pf);
                capture(buf, c);
            }
        }
        uint8_t turn_lx = (cyc & 1) ? 0 : 255;
        for (int f = 1; f <= 25; ++f) {
            strobe ^= 1;
            c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(turn_lx, 0, 128, 128, 0, 0, strobe));
            int pf = cyc * 70 + 45 + f;
            if (pf == 90 || pf == 135 || pf == 180 || pf == 225 || pf == 270) {
                char buf[64];
                std::snprintf(buf, sizeof(buf), "wall_run_%03d", pf);
                capture(buf, c);
            }
        }
    }

    // Scenario reveal_dune: spawn (0,0) is inside the dune-reveal footprint
    // (dome center (0,+448), radius 512, +448 peak), so dune_add ~ +105 lifts
    // the spawn ground out of the lagoon. Visual QA expectation: a golden sand
    // dome fills the view ahead blocking the ruins, and the surfer stands on
    // dry sand (spawn ground ~ +105 above the lagoon floor). Full-forward
    // stick climbs the trochoidal flank: char_z ~ 2*f, char_y rising from
    // (spawn ground + 56) toward summit ground + 56 (summit ground ~ -256 +
    // troch + 448). Telemetry is print-only; QA judges the renders.
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, (1u << 22), strobe));
    step_one_frame(top, fb_pixels.data(), neutral_pkt());
    for (int f = 0; f < 20; ++f) {
        strobe ^= 1;
        step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, 0, strobe));
    }
    c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
    capture("dune_000_spawn", c);
    for (int f = 1; f <= 240; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 0, 128, 128, 0, 0, strobe));
        if (f == 40 || f == 80 || f == 120 || f == 160 || f == 200 || f == 240) {
            char buf[64];
            std::snprintf(buf, sizeof(buf), "dune_%03d_%s", f, (f == 240) ? "summit" : "climb");
            capture(buf, c);
        }
    }

    // Scenario perfect_crest: L2 held (byte 0xFF in btn_word[7:0]; hardware
    // l2_held = byte > 0x20) climbs mon_rise_cnt +1/tick past 192, arming the
    // L2-ramp-lip perfect alternate (perfect_sim). Stick stays neutral so the
    // surfer remains grounded at spawn. Frame 201: X tap (bit 21) with L2
    // still held -> rising edge while grounded && perfect_sim -> vy = 18<<4 =
    // 288, perfect_jump = 1. Airborne timeline: rise 144 ticks (grav 2);
    // echo ring (shockwave_r = 32, land_x/z = apex pos) + 24-tick hang fire
    // ~tick 145 (grav 1); big-jump fall (grav 1) lands ~tick 350-360 with
    // landing ripple (air_ticks >= 18); ring decays +0x14/tick (~30 ticks per
    // fire). Capture numbers count ticks after the X tap frame.
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, (1u << 22), strobe));
    for (int f = 0; f < 20; ++f) {
        strobe ^= 1;
        step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, 0, strobe));
    }
    for (int f = 0; f < 200; ++f) {
        strobe ^= 1;
        step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 0, 0, strobe, 0xFF));
    }
    // Frame 201: X tap with L2 still held; no earlier frame sets bit 21.
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 0, (1u << 21), strobe, 0xFF));
    for (int f = 1; f <= 420; ++f) {
        strobe ^= 1;
        c = step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 8, 0, strobe));
        const char* tag = nullptr;
        if (f == 10 || f == 60) tag = "rise";
        else if (f == 120) tag = "preapex";
        else if (f == 146) tag = "echo";
        else if (f == 160) tag = "hang_ring";
        else if (f == 250) tag = "fall";
        else if (f == 358) tag = "landing";
        else if (f == 385) tag = "landing_ring";
        else if (f == 420) tag = "settled";
        if (tag) {
            char buf[64];
            std::snprintf(buf, sizeof(buf), "crest_%03d_%s", f, tag);
            capture(buf, c);
        }
    }

    delete top;
    return 0;
}

static int run_rings_sweep(const std::string& out_dir) {
    std::cout << ">> Running Torus & Capsule R/Z black-rings sweep -> " << out_dir << std::endl;
    Vsim_top* top = new Vsim_top;
    std::vector<uint32_t> fb_pixels(FB_WIDTH * FB_HEIGHT, 0xFF101820u);
    std::vector<uint32_t> out_pixels(WIN_WIDTH * WIN_HEIGHT, 0xFF000000u);

    top->clk = 0;
    top->pixel_clk = 0;
    top->reset = 1;
    top->usb_data = 0;
    top->drawX = 0;
    top->drawY = 0;
    top->fps_in = 0;
    top->hud_en = 1;
    top->fb_dout_b = 0;
    for (int i = 0; i < 10; ++i) {
        top->clk = !top->clk;
        top->pixel_clk = top->clk;
        top->eval();
    }
    top->reset = 0;

    uint8_t gp_strobe = 0;
    uint8_t ms_strobe = 0;

    auto clock_n = [&](int n) {
        for (int i = 0; i < n; ++i) {
            top->clk = 1; top->eval();
            top->clk = 0;
    top->pixel_clk = 0; top->eval();
        }
    };
    auto send_mouse = [&](int8_t dx, int8_t dy, uint8_t btns) {
        ms_strobe ^= 1;
        top->usb_data = ((uint64_t)ms_strobe << 25) |
                        ((uint64_t)1 << 24) |
                        ((uint64_t)btns << 16) |
                        ((uint64_t)(uint8_t)dy << 8) |
                        ((uint64_t)(uint8_t)dx);
        clock_n(6);
    };
    auto set_pose = [&](int target_x, int target_y, int target_z, int target_r) {
        // Move X/Y via mouse (no btn: x += dx, y -= dy)
        for (int iter = 0; iter < 10; ++iter) {
            int ex = target_x - (int)(int16_t)top->carve_x;
            int ey = target_y - (int)(int16_t)top->carve_y;
            if (ex == 0 && ey == 0) break;
            int8_t dx = (int8_t)std::max(-100, std::min(100, ex));
            int8_t dy = (int8_t)std::max(-100, std::min(100, -ey));
            send_mouse(dx, dy, 0x00);
        }
        // Move Z via right button (z += dy)
        for (int iter = 0; iter < 10; ++iter) {
            int ez = target_z - (int)(int16_t)top->carve_z;
            if (ez == 0) break;
            int8_t dy = (int8_t)std::max(-100, std::min(100, ez));
            send_mouse(0, dy, 0x02);
        }
        // Move R via middle button (r -= dy, clamped [26..218])
        for (int iter = 0; iter < 10; ++iter) {
            int er = target_r - (int)(int16_t)top->carve_radius;
            if (er == 0) break;
            int8_t dy = (int8_t)std::max(-100, std::min(100, -er));
            send_mouse(0, dy, 0x04);
        }
    };
    auto neutral_pkt = [&]() {
        gp_strobe ^= 1;
        return pack_gamepad_raw(128, 128, 128, 128, 8, 0, gp_strobe);
    };
    auto set_tool = [&](int target_tool) {
        while ((int)top->tool_shape != target_tool) {
            gp_strobe ^= 1;
            step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 6, 0, gp_strobe));
            step_one_frame(top, fb_pixels.data(), neutral_pkt());
        }
    };
    auto capture = [&](const std::string& name) {
        uint64_t c = step_one_frame(top, fb_pixels.data(), neutral_pkt());
        uint8_t hw_fps = (c > 0) ? (uint8_t)std::min<uint64_t>(255, 100000000ULL / c) : 0;
        top->fps_in = hw_fps;
        top->hud_en = 1;
        clock_n(6);
        render_color_mapper_640x480(top, fb_pixels.data(), out_pixels.data());
        std::string full_path = out_dir + "/" + name + ".ppm";
        bool ok = save_ppm(full_path, out_pixels.data(), WIN_WIDTH, WIN_HEIGHT);
        std::cout << "  [" << (ok ? "OK" : "FAIL") << "] " << name
                  << " | hw_fps=" << (int)hw_fps
                  << " tool=" << (int)top->tool_shape
                  << " pos=(" << (int16_t)top->carve_x << "," << (int16_t)top->carve_y
                  << "," << (int16_t)top->carve_z << ") R=" << (int16_t)top->carve_radius
                  << std::endl;
    };

    // Warm up 1 frame
    step_one_frame(top, fb_pixels.data(), neutral_pkt());

    // Torus sweep (tool_shape = 3) centered at (0, 0) across sizes and Z depths
    set_tool(3);
    set_pose(0, 0, -240, 140); capture("ring_01_torus_r140_z-240");
    set_pose(0, 0, -200, 180); capture("ring_02_torus_r180_z-200");
    set_pose(0, 0, -160, 210); capture("ring_03_torus_r210_z-160");
    set_pose(0, 0, -100, 180); capture("ring_04_torus_r180_z-100");
    set_pose(0, 0, -256, 200); capture("ring_05_torus_r200_z-256");

    // Capsule sweep (tool_shape = 2) centered at (0, 0) across sizes and Z depths
    set_tool(2);
    set_pose(0, 0, -220, 150); capture("ring_06_capsule_r150_z-220");
    set_pose(0, 0, -160, 200); capture("ring_07_capsule_r200_z-160");
    set_pose(0, 0, -100, 180); capture("ring_08_capsule_r180_z-100");

    delete top;
    return 0;
}

static SDL_GameController* open_first_controller() {
    for (int i = 0; i < SDL_NumJoysticks(); ++i) {
        if (SDL_IsGameController(i)) {
            SDL_GameController* pad = SDL_GameControllerOpen(i);
            if (pad) {
                std::cout << ">> Gamepad connected: " << SDL_GameControllerName(pad) << std::endl;
                return pad;
            }
        }
    }
    return nullptr;
}

static int run_anim_test(const std::string& out_dir) {
    std::cout << ">> Running HARPU animated multi-frame verification -> " << out_dir << std::endl;
    Vsim_top* top = new Vsim_top;
    std::vector<uint32_t> fb_pixels(FB_WIDTH * FB_HEIGHT, 0xFF101820u);
    std::vector<uint32_t> out_pixels(WIN_WIDTH * WIN_HEIGHT, 0xFF000000u);

    top->clk = 0; top->pixel_clk = 0; top->reset = 1;
    top->usb_data = 0; top->drawX = 0; top->drawY = 0;
    top->fps_in = 0; top->hud_en = 1; top->fb_dout_b = 0;
    for (int i = 0; i < 10; ++i) {
        top->clk = !top->clk; top->pixel_clk = top->clk; top->eval();
    }
    top->reset = 0;

    uint8_t strobe = 0;
    auto neutral_pkt = [&]() {
        strobe ^= 1;
        return pack_gamepad_raw(128, 128, 128, 128, 8, 0, strobe);
    };

    // Toggle animation ON via D-Pad Up (dpad = 0)
    strobe ^= 1;
    step_one_frame(top, fb_pixels.data(), pack_gamepad_raw(128, 128, 128, 128, 0, 0, strobe));
    uint64_t cycles = step_one_frame(top, fb_pixels.data(), neutral_pkt());

    auto capture_frame = [&](int frame_idx, uint64_t cyc) {
        uint8_t hw_fps = (cyc > 0) ? (uint8_t)std::min<uint64_t>(255, 100000000ULL / cyc) : 0;
        top->fps_in = hw_fps;
        top->hud_en = 1;
        for (int i = 0; i < 6; ++i) {
            top->clk = 1; top->eval();
            top->clk = 0; top->pixel_clk = 0; top->eval();
        }
        render_color_mapper_640x480(top, fb_pixels.data(), out_pixels.data());
        char buf[64];
        std::snprintf(buf, sizeof(buf), "anim_%02d.ppm", frame_idx);
        std::string full_path = out_dir + "/" + buf;
        bool ok = save_ppm(full_path, out_pixels.data(), WIN_WIDTH, WIN_HEIGHT);
        std::cout << (ok ? "  [OK] " : "  [FAIL] ") << full_path
                  << " | frame=" << frame_idx << " cycles=" << cyc << " hw_fps=" << (int)hw_fps << std::endl;
    };

    capture_frame(0, cycles);
    for (int f = 1; f <= 45; ++f) {
        cycles = step_one_frame(top, fb_pixels.data(), neutral_pkt());
        if (f == 15 || f == 30 || f == 45) {
            capture_frame(f, cycles);
        }
    }

    delete top;
    return 0;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--headless") == 0) {
            std::string out_dir = (i + 1 < argc) ? argv[i + 1] : ".";
            return run_headless_suite(out_dir);
        }
        if (std::strcmp(argv[i], "--sweep-rings") == 0) {
            std::string out_dir = (i + 1 < argc) ? argv[i + 1] : ".";
            return run_rings_sweep(out_dir);
        }
        if (std::strcmp(argv[i], "--anim-test") == 0) {
            std::string out_dir = (i + 1 < argc) ? argv[i + 1] : ".";
            return run_anim_test(out_dir);
        }
    }

    std::cout << "======================================================" << std::endl;
    std::cout << " HARPU 3D Raymarching Simulator (Verilator + SDL2)    " << std::endl;
    std::cout << " PS5 DualSense Controls (auto-detected):              " << std::endl;
    std::cout << "   [L-Stick] Move X/Y (or Light Azimuth/Elev)         " << std::endl;
    std::cout << "   [R-Stick] Radius (X) / Depth Z (Y)                 " << std::endl;
    std::cout << "   [Square] Mode | [Triangle/Cross] Carve | [O] Reset " << std::endl;
    std::cout << "   [L1/R1] Material Palette | [D-Pad] Modifiers       " << std::endl;
    std::cout << " Mouse / Keyboard Fallback:                           " << std::endl;
    std::cout << "   [Mouse] Pan/Toggle/Z/R | [WASD/QE/RF/Space] | [ESC]" << std::endl;
    std::cout << "======================================================" << std::endl;

    std::cout << "[1/4] Initializing SDL2 (Video + GameController)..." << std::flush;
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER) < 0) {
        std::cerr << " FAIL: " << SDL_GetError() << std::endl;
        return 1;
    }
    std::cout << " OK." << std::endl;

    SDL_GameController* gamepad = open_first_controller();

    std::cout << "[2/4] Creating Window (" << WIN_WIDTH << "x" << WIN_HEIGHT << ")..." << std::flush;
    SDL_Window* window = SDL_CreateWindow(
        "HARPU 3D Raymarching Hardware Preview [24-Bit TrueColor + HUD]",
        SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
        WIN_WIDTH, WIN_HEIGHT,
        SDL_WINDOW_SHOWN | SDL_WINDOW_RESIZABLE
    );
    if (!window) {
        std::cerr << " FAIL: " << SDL_GetError() << std::endl;
        SDL_Quit();
        return 1;
    }
    std::cout << " OK." << std::endl;

    std::cout << "[3/4] Creating Renderer & Framebuffer Texture..." << std::flush;
    SDL_SetHint(SDL_HINT_RENDER_VSYNC, "0");
    SDL_Renderer* renderer = SDL_CreateRenderer(window, -1, SDL_RENDERER_ACCELERATED);
    if (!renderer) {
        renderer = SDL_CreateRenderer(window, -1, SDL_RENDERER_SOFTWARE);
    }
    SDL_SetHint(SDL_HINT_RENDER_SCALE_QUALITY, "nearest");

    SDL_Texture* texture = SDL_CreateTexture(
        renderer,
        SDL_PIXELFORMAT_ARGB8888,
        SDL_TEXTUREACCESS_STREAMING,
        WIN_WIDTH, WIN_HEIGHT
    );
    std::cout << " OK." << std::endl;

    std::vector<uint32_t> fb_pixels(FB_WIDTH * FB_HEIGHT, 0xFF101820u);
    std::vector<uint32_t> out_pixels(WIN_WIDTH * WIN_HEIGHT, 0xFF101820u);

    SDL_UpdateTexture(texture, NULL, out_pixels.data(), WIN_WIDTH * sizeof(uint32_t));
    SDL_RenderClear(renderer);
    SDL_RenderCopy(renderer, texture, NULL, NULL);
    SDL_RenderPresent(renderer);

    std::cout << "[4/4] Powering on Verilated Hardware Core..." << std::flush;
    Vsim_top* top = new Vsim_top;

    // Power-on Reset Sequence
    top->clk = 0;
    top->pixel_clk = 0;
    top->reset = 1;
    top->usb_data = 0;
    top->drawX = 0;
    top->drawY = 0;
    top->fps_in = 0;
    top->hud_en = 1;
    top->fb_dout_b = 0;
    for (int i = 0; i < 10; i++) {
        top->clk = !top->clk;
        top->pixel_clk = top->clk;
        top->eval();
    }
    top->reset = 0;
    std::cout << " OK." << std::endl;
    std::cout << ">> Simulator running! Press ESC in the SDL window to exit. <<" << std::endl;
    std::cout << ">> Keyboard (when no gamepad): M=Mode(CARVE/LIGHT/CAM), WASD=Move, Arrows=Yaw/Pitch, P=Anim, R=Reset <<" << std::endl;

    bool running = true;
    uint8_t current_keycode = KEY_NONE;
    uint8_t mouse_strobe = 0;
    uint8_t gamepad_strobe = 0;
    uint8_t mouse_buttons = 0;
    int accum_dx = 0;
    int accum_dy = 0;

    auto last_fps_time = std::chrono::steady_clock::now();
    auto last_render_time = std::chrono::steady_clock::now();
    int frames_rendered = 0;
    float current_fps = 0.0f;
    uint64_t frame_cycles = 0;
    uint8_t hw_fps = 0;
    const int BATCH_SIZE = 1024;
    const char* mode_names[4] = {"CARVE", "LIGHT", "CAM", "MODE3"};
    const char* surf_names[4] = {"SMOOTH", "GYROID", "ROCKY", "RIB"};
    const char* tool_names[4] = {"SPH", "BOX", "CAP", "TOR"};

    while (running && !Verilated::gotFinish()) {
        SDL_Event event;
        bool mouse_active = false;

        while (SDL_PollEvent(&event)) {
            if (event.type == SDL_QUIT) {
                running = false;
            } else if (event.type == SDL_CONTROLLERDEVICEADDED) {
                if (!gamepad) {
                    gamepad = open_first_controller();
                }
            } else if (event.type == SDL_CONTROLLERDEVICEREMOVED) {
                if (gamepad && event.cdevice.which == SDL_JoystickInstanceID(SDL_GameControllerGetJoystick(gamepad))) {
                    std::cout << ">> Gamepad disconnected." << std::endl;
                    SDL_GameControllerClose(gamepad);
                    gamepad = open_first_controller();
                }
            } else if (event.type == SDL_KEYDOWN) {
                if (event.key.keysym.sym == SDLK_ESCAPE) {
                    running = false;
                } else {
                    current_keycode = translate_sdl_key(event.key.keysym.sym);
                }
            } else if (event.type == SDL_KEYUP) {
                if (translate_sdl_key(event.key.keysym.sym) == current_keycode) {
                    current_keycode = KEY_NONE;
                }
            } else if (event.type == SDL_MOUSEMOTION) {
                accum_dx += event.motion.xrel;
                accum_dy += event.motion.yrel;
                mouse_active = true;
            } else if (event.type == SDL_MOUSEBUTTONDOWN) {
                if (event.button.button == SDL_BUTTON_LEFT)   mouse_buttons |= 0x01;
                if (event.button.button == SDL_BUTTON_RIGHT)  mouse_buttons |= 0x02;
                if (event.button.button == SDL_BUTTON_MIDDLE) mouse_buttons |= 0x04;
                mouse_active = true;
            } else if (event.type == SDL_MOUSEBUTTONUP) {
                if (event.button.button == SDL_BUTTON_LEFT)   mouse_buttons &= ~0x01;
                if (event.button.button == SDL_BUTTON_RIGHT)  mouse_buttons &= ~0x02;
                if (event.button.button == SDL_BUTTON_MIDDLE) mouse_buttons &= ~0x04;
                mouse_active = true;
            }
        }

        if (gamepad) {
            gamepad_strobe ^= 1;
            top->usb_data = pack_gamepad_packet(gamepad, gamepad_strobe);
        } else {
            // Synthesize 64-bit DualSense packet from keyboard state so CAM / ANIM / modes work without a gamepad
            const Uint8* ks = SDL_GetKeyboardState(NULL);
            uint8_t lx = 128, ly = 128, rx = 128, ry = 128;
            uint8_t dpad = 0x08; // Neutral
            uint32_t btn_mask = 0;

            if (ks[SDL_SCANCODE_A]) lx = 32;
            if (ks[SDL_SCANCODE_D]) lx = 224;
            if (ks[SDL_SCANCODE_W]) ly = 32;
            if (ks[SDL_SCANCODE_S]) ly = 224;

            if (ks[SDL_SCANCODE_LEFT]  || ks[SDL_SCANCODE_J]) rx = 48;
            if (ks[SDL_SCANCODE_RIGHT] || ks[SDL_SCANCODE_L]) rx = 208;
            if (ks[SDL_SCANCODE_UP]    || ks[SDL_SCANCODE_I]) ry = 48;
            if (ks[SDL_SCANCODE_DOWN]  || ks[SDL_SCANCODE_K]) ry = 208;

            if (ks[SDL_SCANCODE_P] || ks[SDL_SCANCODE_SPACE]) dpad = 0x00; // D-Pad Up (toggle animation)
            else if (ks[SDL_SCANCODE_G])                      dpad = 0x02; // D-Pad Right (surface_mode)
            else if (ks[SDL_SCANCODE_T])                      dpad = 0x06; // D-Pad Left (tool_shape)

            if (ks[SDL_SCANCODE_M] || ks[SDL_SCANCODE_TAB])   btn_mask |= (1u << 20); // Square (cycle control_mode)
            if (ks[SDL_SCANCODE_R])                           btn_mask |= (1u << 22); // Circle (reset)
            if (ks[SDL_SCANCODE_Q])                           btn_mask |= (1u << 24); // L1 (prev material)
            if (ks[SDL_SCANCODE_E])                           btn_mask |= (1u << 25); // R1 (next material)

            gamepad_strobe ^= 1;
            top->usb_data = pack_gamepad_raw(lx, ly, rx, ry, dpad, btn_mask, gamepad_strobe);
        }

        bool frame_done_flag = false;

        for (int step = 0; step < BATCH_SIZE; ++step) {
            top->clk = 1;
            top->eval();

            if (top->fb_we) {
                uint32_t addr = top->fb_addr;
                if (addr < (uint32_t)(FB_WIDTH * FB_HEIGHT)) {
                    fb_pixels[addr] = 0xFF000000u | (top->fb_din & 0x00FFFFFFu);
                }
            }

            if (top->frame_done) {
                frame_done_flag = true;
                if (frame_cycles > 0) {
                    hw_fps = (uint8_t)std::min<uint64_t>(255, 100000000ULL / frame_cycles);
                    top->fps_in = hw_fps;
                }
                frame_cycles = 0;
            } else {
                frame_cycles++;
            }

            top->clk = 0;
    top->pixel_clk = 0;
            top->eval();
        }
        main_time += (BATCH_SIZE * 2);

        auto now = std::chrono::steady_clock::now();

        if (frame_done_flag || (now - last_render_time) >= std::chrono::milliseconds(33)) {
            last_render_time = now;
            // Fast C++ RGB565 2D bilinear blit in interactive mode (full RTL color_mapper runs in --headless)
            render_fast_bilinear_640x480(fb_pixels.data(), out_pixels.data());
            SDL_UpdateTexture(texture, NULL, out_pixels.data(), WIN_WIDTH * sizeof(uint32_t));
            SDL_RenderClear(renderer);
            SDL_RenderCopy(renderer, texture, NULL, NULL);
            SDL_RenderPresent(renderer);
        }

        if (frame_done_flag) {
            frames_rendered++;
            std::chrono::duration<float> elapsed = now - last_fps_time;
            if (elapsed.count() >= 0.5f) {
                current_fps = frames_rendered / elapsed.count();
                frames_rendered = 0;
                last_fps_time = now;

                float cx = (float)(int16_t)top->carve_x / 256.0f;
                float cy = (float)(int16_t)top->carve_y / 256.0f;
                float cz = (float)(int16_t)top->carve_z / 256.0f;
                float cr = (float)(int16_t)top->carve_radius / 256.0f;

                char title[220];
                snprintf(title, sizeof(title),
                    "HARPU 3D | Sim:%.1f HW:%u FPS | %s | %s | %s | Mat:%u | Carve:[%.2f, %.2f, %.2f] R:%.2f %s",
                    current_fps, (unsigned)hw_fps, mode_names[top->control_mode & 3], surf_names[top->surface_mode & 3],
                    tool_names[top->tool_shape & 3], top->sphere_material & 3,
                    cx, cy, cz, cr, top->carve_en ? "[ON]" : "[OFF]");
                SDL_SetWindowTitle(window, title);
            }
        }
    }

    if (gamepad) SDL_GameControllerClose(gamepad);
    SDL_DestroyTexture(texture);
    SDL_DestroyRenderer(renderer);
    SDL_DestroyWindow(window);
    SDL_Quit();

    delete top;
    return 0;
}
