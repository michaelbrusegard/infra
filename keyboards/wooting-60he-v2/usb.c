#include "usb.h"

#include <string.h>

#include "scan_stats.h"
#include "stm32u5xx.h"
#include "timer.h"
#include "tusb.h"

#ifndef VENDOR_ID
#    define VENDOR_ID 0xFEED
#endif
#ifndef PRODUCT_ID
#    define PRODUCT_ID 0x60E2
#endif
#ifndef DEVICE_VER
#    define DEVICE_VER 0x0001
#endif
#ifndef MANUFACTURER
#    define MANUFACTURER "Wooting"
#endif
#ifndef PRODUCT
#    define PRODUCT "60HE v2 (QMK)"
#endif

#define REPORT_SIZE WOOTING_USB_REPORT_SIZE
#define BOOT_SIZE 8
#define KEY_BITS (8 * (REPORT_SIZE - 1))
#define QUEUE_SIZE 16
#define EP_IN 0x81
#define EP_SIZE 32
#define GAMING_EP_IN 0x82
#define GAMING_EP_SIZE 8
#define GAMING_EP_INTERVAL 10

/* The boot protocol's phantom state, in every key slot, for more than six keys. */
#define ERROR_ROLLOVER 0x01

_Static_assert(EP_SIZE >= REPORT_SIZE && CFG_TUD_HID_EP_BUFSIZE >= EP_SIZE, "a keyboard report fits one packet and TinyUSB's buffer");

enum { ITF_KEYBOARD, ITF_GAMING, ITF_COUNT };

/* SYSCFG OTGHSPHYCR.CLKSEL for a 32 MHz reference, as the stock firmware sets it. */
#define PHY_CLKSEL_32MHZ 0xBu

enum { STRING_LANGID, STRING_MANUFACTURER, STRING_PRODUCT, STRING_COUNT };

/*
 * The keyboard in report protocol, as the stock firmware's: the modifier
 * bits, then one bit per key usage from 0x00 to 0xEF, and the five LEDs. In
 * boot protocol the same endpoint carries the 8-byte boot report instead.
 */
static const uint8_t report_descriptor[] = {
    HID_USAGE_PAGE(HID_USAGE_PAGE_DESKTOP),
    HID_USAGE(HID_USAGE_DESKTOP_KEYBOARD),
    HID_COLLECTION(HID_COLLECTION_APPLICATION),
    HID_USAGE_PAGE(HID_USAGE_PAGE_KEYBOARD),
    HID_USAGE_MIN(0xE0),
    HID_USAGE_MAX(0xE7),
    HID_LOGICAL_MIN(0),
    HID_LOGICAL_MAX(1),
    HID_REPORT_SIZE(1),
    HID_REPORT_COUNT(8),
    HID_INPUT(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),
    HID_USAGE_MIN(0),
    HID_USAGE_MAX(KEY_BITS - 1),
    HID_REPORT_COUNT(KEY_BITS),
    HID_INPUT(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),
    HID_USAGE_PAGE(HID_USAGE_PAGE_LED),
    HID_USAGE_MIN(1),
    HID_USAGE_MAX(5),
    HID_REPORT_COUNT(5),
    HID_OUTPUT(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),
    HID_REPORT_SIZE(3),
    HID_REPORT_COUNT(1),
    HID_OUTPUT(HID_CONSTANT),
    HID_COLLECTION_END,
};

/*
 * Gaming mode, set by the host's gaming toggle: one vendor output report of a
 * single byte, 1 for on, with no report ID. It is its own interface so the
 * host can grant access to it without exposing the keyboard's keystrokes.
 * The same interface answers a feature report read with the scanner's
 * timing, laid out in scan_stats.h, and takes a feature report write of
 * the same length as music lighting, laid out in usb.h.
 */
static const uint8_t gaming_report_descriptor[] = {
    HID_USAGE_PAGE_N(0xFF57, 2),
    HID_USAGE(0x01),
    HID_COLLECTION(HID_COLLECTION_APPLICATION),
    HID_USAGE(0x01),
    HID_LOGICAL_MIN(0),
    HID_LOGICAL_MAX(1),
    HID_REPORT_SIZE(8),
    HID_REPORT_COUNT(1),
    HID_OUTPUT(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),
    HID_USAGE(0x02),
    HID_LOGICAL_MAX_N(255, 2),
    HID_REPORT_COUNT(WOOTING_SCAN_STATS_SIZE),
    HID_FEATURE(HID_DATA | HID_VARIABLE | HID_ABSOLUTE),
    HID_COLLECTION_END,
};

_Static_assert(WOOTING_SCAN_STATS_SIZE <= CFG_TUD_HID_EP_BUFSIZE, "the scan report fits TinyUSB's control buffer");
_Static_assert(WOOTING_MUSIC_SIZE == WOOTING_SCAN_STATS_SIZE, "the music report is the feature report the descriptor declares");

static const tusb_desc_device_t device_descriptor = {
    .bLength = sizeof(tusb_desc_device_t),
    .bDescriptorType = TUSB_DESC_DEVICE,
    .bcdUSB = 0x0200,
    .bDeviceClass = 0,
    .bDeviceSubClass = 0,
    .bDeviceProtocol = 0,
    .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE,
    .idVendor = VENDOR_ID,
    .idProduct = PRODUCT_ID,
    .bcdDevice = DEVICE_VER,
    .iManufacturer = STRING_MANUFACTURER,
    .iProduct = STRING_PRODUCT,
    .iSerialNumber = 0,
    .bNumConfigurations = 1,
};

static const tusb_desc_device_qualifier_t qualifier_descriptor = {
    .bLength = sizeof(tusb_desc_device_qualifier_t),
    .bDescriptorType = TUSB_DESC_DEVICE_QUALIFIER,
    .bcdUSB = 0x0200,
    .bDeviceClass = 0,
    .bDeviceSubClass = 0,
    .bDeviceProtocol = 0,
    .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE,
    .bNumConfigurations = 1,
    .bReserved = 0,
};

/*
 * The packet sizes and bInterval 1 are valid at both speeds: the host polls
 * the keyboard every 125 us at high speed and every 1 ms at full speed, so the
 * same bytes serve as the other speed configuration.
 */
#define CONFIG_TOTAL_LEN (TUD_CONFIG_DESC_LEN + ITF_COUNT * TUD_HID_DESC_LEN)
static const uint8_t config_descriptor[CONFIG_TOTAL_LEN] = {
    TUD_CONFIG_DESCRIPTOR(1, ITF_COUNT, 0, CONFIG_TOTAL_LEN, TUSB_DESC_CONFIG_ATT_REMOTE_WAKEUP, 500),
    TUD_HID_DESCRIPTOR(ITF_KEYBOARD, 0, HID_ITF_PROTOCOL_KEYBOARD, sizeof(report_descriptor), EP_IN, EP_SIZE, 1),
    TUD_HID_DESCRIPTOR(ITF_GAMING, 0, HID_ITF_PROTOCOL_NONE, sizeof(gaming_report_descriptor), GAMING_EP_IN, GAMING_EP_SIZE, GAMING_EP_INTERVAL),
};
static uint8_t other_speed_descriptor[CONFIG_TOTAL_LEN];

/*
 * Key states, in the report protocol's layout, waiting for the host. Each is
 * turned into a report for the host's protocol only as it is sent, so a
 * protocol switch applies to everything still queued.
 */
static uint8_t queue[QUEUE_SIZE][REPORT_SIZE];
static uint8_t queue_head;
static uint8_t queue_count;

/* The latest key state from QMK, and the last report handed to the host. */
static uint8_t latest[REPORT_SIZE];
static uint8_t sent[REPORT_SIZE];
static uint8_t sent_len;

static uint8_t         leds;
static bool            gaming;
static wooting_music_t music;
static bool            music_heard;

static bool any_key(const uint8_t state[REPORT_SIZE]) {
    for (int i = 0; i < REPORT_SIZE; i++) {
        if (state[i]) return true;
    }
    return false;
}

/*
 * The boot report: modifier bits, a reserved byte, then up to six keys in
 * usage order. Past six keys every slot holds the rollover error, as the
 * boot protocol requires.
 */
static uint8_t boot_report(const uint8_t state[REPORT_SIZE], uint8_t report[BOOT_SIZE]) {
    memset(report, 0, BOOT_SIZE);
    report[0] = state[0];
    uint8_t slot = 2;
    for (unsigned usage = 1; usage < KEY_BITS; usage++) {
        if (!(state[1 + usage / 8] & (1u << (usage % 8)))) continue;
        if (slot == BOOT_SIZE) {
            memset(report + 2, ERROR_ROLLOVER, BOOT_SIZE - 2);
            break;
        }
        report[slot++] = (uint8_t)usage;
    }
    return BOOT_SIZE;
}

static uint8_t format(const uint8_t state[REPORT_SIZE], uint8_t report[REPORT_SIZE]) {
    if (tud_hid_n_get_protocol(ITF_KEYBOARD) == HID_PROTOCOL_BOOT) return boot_report(state, report);
    memcpy(report, state, REPORT_SIZE);
    return REPORT_SIZE;
}

/*
 * When the host falls more than QUEUE_SIZE states behind, the backlog is
 * replaced by the newest state, so the host catches up to the current keys
 * and no release is lost, though short taps can be.
 */
static void enqueue(const uint8_t state[REPORT_SIZE]) {
    if (queue_count == QUEUE_SIZE) queue_count = 0;
    memcpy(queue[(queue_head + queue_count) % QUEUE_SIZE], state, REPORT_SIZE);
    queue_count++;
}

/* Reports identical to the last one sent, such as two rollover states, are skipped. */
static void pump(void) {
    while (queue_count && tud_hid_n_ready(ITF_KEYBOARD)) {
        uint8_t report[REPORT_SIZE];
        uint8_t len = format(queue[queue_head], report);
        if (len != sent_len || memcmp(report, sent, len) != 0) {
            if (!tud_hid_n_report(ITF_KEYBOARD, 0, report, len)) return;
            memcpy(sent, report, len);
            sent_len = len;
        }
        queue_head = (queue_head + 1) % QUEUE_SIZE;
        queue_count--;
    }
}

/*
 * After enumeration or resume the host needs only the current state, and
 * gets it even if it matches the last report it was sent.
 */
static void resync(void) {
    queue_count = 0;
    sent_len    = 0;
    enqueue(latest);
    pump();
}

static void phy_init(void) {
    RCC->AHB3ENR |= RCC_AHB3ENR_PWREN;
    RCC->APB3ENR |= RCC_APB3ENR_SYSCFGEN;
    RCC->AHB2ENR1 |= RCC_AHB2ENR1_GPIOAEN;
    (void)RCC->AHB2ENR1;

    RCC->PLL1CFGR |= RCC_PLL1CFGR_PLL1PEN;
    RCC->CCIPR2 = (RCC->CCIPR2 & ~RCC_CCIPR2_USBPHYCSEL) | RCC_CCIPR2_USBPHYCSEL_0;
    SYSCFG->OTGHSPHYCR = (SYSCFG->OTGHSPHYCR & ~SYSCFG_OTGHSPHYCR_CLKSEL) | (PHY_CLKSEL_32MHZ << SYSCFG_OTGHSPHYCR_CLKSEL_Pos);

    /* PA11 is DM and PA12 DP, on AF10 at very high speed with no pull. */
    GPIOA->MODER = (GPIOA->MODER & ~(GPIO_MODER_MODE11 | GPIO_MODER_MODE12)) | GPIO_MODER_MODE11_1 | GPIO_MODER_MODE12_1;
    GPIOA->OTYPER &= ~(GPIO_OTYPER_OT11 | GPIO_OTYPER_OT12);
    GPIOA->OSPEEDR |= GPIO_OSPEEDR_OSPEED11 | GPIO_OSPEEDR_OSPEED12;
    GPIOA->PUPDR &= ~(GPIO_PUPDR_PUPD11 | GPIO_PUPDR_PUPD12);
    GPIOA->AFR[1] = (GPIOA->AFR[1] & ~(GPIO_AFRH_AFSEL11 | GPIO_AFRH_AFSEL12)) | (10u << GPIO_AFRH_AFSEL11_Pos) | (10u << GPIO_AFRH_AFSEL12_Pos);

    RCC->AHB2ENR1 |= RCC_AHB2ENR1_OTGEN | RCC_AHB2ENR1_USBPHYCEN;
    (void)RCC->AHB2ENR1;

    PWR->SVMCR |= PWR_SVMCR_USV;
    PWR->VOSR |= PWR_VOSR_USBPWREN | PWR_VOSR_USBBOOSTEN;

    SYSCFG->OTGHSPHYTUNER2 = (SYSCFG->OTGHSPHYTUNER2 & ~(SYSCFG_OTGHSPHYTUNER2_COMPDISTUNE | SYSCFG_OTGHSPHYTUNER2_SQRXTUNE)) | (2u << SYSCFG_OTGHSPHYTUNER2_COMPDISTUNE_Pos);
    SYSCFG->OTGHSPHYCR |= SYSCFG_OTGHSPHYCR_EN;
}

void wooting_usb_init(void) {
    memcpy(other_speed_descriptor, config_descriptor, CONFIG_TOTAL_LEN);
    other_speed_descriptor[1] = TUSB_DESC_OTHER_SPEED_CONFIG;

    phy_init();

    /* TinyUSB only enables the interrupt, at whatever priority the bootloader left it. */
    NVIC_SetPriority(OTG_HS_IRQn, 0);

    const tusb_rhport_init_t init = {.role = TUSB_ROLE_DEVICE, .speed = TUSB_SPEED_HIGH};
    tusb_init(0, &init);
}

void wooting_usb_task(void) {
    tud_task();
    pump();
}

void wooting_usb_send_keyboard(const uint8_t state[REPORT_SIZE]) {
    memcpy(latest, state, REPORT_SIZE);

    if (tud_suspended()) {
        if (any_key(state)) tud_remote_wakeup();
        return;
    }
    if (!tud_mounted()) return;

    enqueue(state);
    pump();
}

uint8_t wooting_usb_leds(void) {
    return leds;
}

bool wooting_usb_gaming(void) {
    return gaming;
}

bool wooting_usb_active(void) {
    return tud_mounted() && !tud_suspended();
}

void OTG_HS_IRQHandler(void) {
    tusb_int_handler(0, true);
}

uint32_t tusb_time_millis_api(void) {
    return timer_read32();
}

void tud_mount_cb(void) {
    leds        = 0;
    gaming      = false;
    music_heard = false;
    resync();
}

void tud_umount_cb(void) {
    leds        = 0;
    gaming      = false;
    music_heard = false;
}

void tud_resume_cb(void) {
    resync();
}

/*
 * The host switches protocol with keys possibly held, so its first report in
 * the new protocol carries them: queued states go out in the new format, and
 * the current state is sent even if nothing changes. A report already handed
 * to the controller still goes out in the format it was built in.
 */
void tud_hid_set_protocol_cb(uint8_t instance, uint8_t protocol) {
    (void)protocol;
    if (instance != ITF_KEYBOARD) return;
    sent_len = 0;
    if (queue_count == 0) enqueue(latest);
    pump();
}

uint16_t tud_hid_get_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type, uint8_t *buffer, uint16_t reqlen) {
    (void)report_id;
    if (instance == ITF_GAMING) {
        if (report_type == HID_REPORT_TYPE_FEATURE) {
            if (reqlen < WOOTING_SCAN_STATS_SIZE) return 0;
            wooting_scan_stats(buffer);
            return WOOTING_SCAN_STATS_SIZE;
        }
        if (report_type != HID_REPORT_TYPE_OUTPUT || reqlen < 1) return 0;
        buffer[0] = gaming;
        return 1;
    }
    uint8_t report[REPORT_SIZE];
    uint8_t len = format(latest, report);
    if (report_type != HID_REPORT_TYPE_INPUT || reqlen < len) return 0;
    memcpy(buffer, report, len);
    return len;
}

static bool music_valid(const uint8_t *report) {
    uint8_t flags = report[4];
    if (memcmp(report, "WML", 3) != 0 || report[3] != 2 || flags & ~(WOOTING_MUSIC_PLAYING | WOOTING_MUSIC_ART)) return false;
    if (flags == WOOTING_MUSIC_ART) return false;
    for (int i = 5; i < WOOTING_MUSIC_SIZE; i++) {
        bool zero = i == 5 || i >= 12 + WOOTING_MUSIC_BANDS || !(flags & WOOTING_MUSIC_PLAYING) || (i < 12 && !(flags & WOOTING_MUSIC_ART));
        if (zero && report[i]) return false;
    }
    return true;
}

static void set_music(const uint8_t *report) {
    if (!music_valid(report)) return;
    music_heard = true;
    music.flags = report[4];
    music.at    = timer_read32();
    memcpy(music.a, report + 6, 3);
    memcpy(music.b, report + 9, 3);
    memcpy(music.bands, report + 12, WOOTING_MUSIC_BANDS);
}

bool wooting_usb_music(wooting_music_t *out) {
    if (!music_heard) return false;
    *out = music;
    return true;
}

void tud_hid_set_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type, const uint8_t *buffer, uint16_t bufsize) {
    if (instance == ITF_GAMING && report_type == HID_REPORT_TYPE_FEATURE) {
        if (report_id == 0 && bufsize == WOOTING_MUSIC_SIZE) set_music(buffer);
        return;
    }
    if (report_type != HID_REPORT_TYPE_OUTPUT || bufsize < 1) return;
    if (instance == ITF_GAMING) {
        gaming = buffer[0] == 1;
    } else {
        leds = buffer[0];
    }
}

const uint8_t *tud_hid_descriptor_report_cb(uint8_t instance) {
    return instance == ITF_GAMING ? gaming_report_descriptor : report_descriptor;
}

const uint8_t *tud_descriptor_device_cb(void) {
    return (const uint8_t *)&device_descriptor;
}

const uint8_t *tud_descriptor_device_qualifier_cb(void) {
    return (const uint8_t *)&qualifier_descriptor;
}

const uint8_t *tud_descriptor_configuration_cb(uint8_t index) {
    (void)index;
    return config_descriptor;
}

const uint8_t *tud_descriptor_other_speed_configuration_cb(uint8_t index) {
    (void)index;
    return other_speed_descriptor;
}

const uint16_t *tud_descriptor_string_cb(uint8_t index, uint16_t langid) {
    (void)langid;
    static uint16_t descriptor[32];
    static const char *const strings[STRING_COUNT] = {
        [STRING_MANUFACTURER] = MANUFACTURER,
        [STRING_PRODUCT] = PRODUCT,
    };
    size_t len;

    if (index == STRING_LANGID) {
        descriptor[1] = 0x0409;
        len = 1;
    } else if (index < STRING_COUNT) {
        const char *s = strings[index];
        len = strlen(s);
        if (len > 31) len = 31;
        for (size_t i = 0; i < len; i++) descriptor[1 + i] = (uint8_t)s[i];
    } else {
        return NULL;
    }
    descriptor[0] = (uint16_t)((TUSB_DESC_STRING << 8) | (2 * len + 2));
    return descriptor;
}
