/*
 * Board panel for the FreeRTOS image: switches and buttons through an AXI GPIO
 * interrupt, the 7-segment display through rtos/rtl/seg7_scan.v, and the
 * ADT7420 temperature sensor through AXI IIC.
 *
 * The GPIO interrupt does the minimum: clear the GPIO's interrupt status and
 * notify the panel task. Debouncing and drawing happen in the task, so the
 * ISR stays short and the other tasks keep their deadlines.
 */
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"
#include "semphr.h"
#include "xparameters.h"
#include "xil_printf.h"
#include "xgpio.h"
#include "xil_io.h"
#include "net.h"
#include "panel.h"

#define ADT7420_ADDRESS   0x4Bu   /* A0 and A1 tied high on the Nexys A7 */
#define ADT7420_TEMP      0x00u
#define ADT7420_ID        0x0Bu
#define ADT7420_ID_VALUE  0xCBu
#define DEBOUNCE_MS       20u
#define REDRAW_MS         100u
#define SCROLL_MS         400u

enum { PAGE_IP, PAGE_TEMP, PAGE_UPTIME, PAGE_SWITCHES, PAGE_COUNT };

volatile uint32_t panel_switches, panel_presses, panel_irqs;
volatile int32_t temp_centi = TEMP_INVALID;
static volatile uint32_t temp_errors;
static volatile int panel_running, temp_running;
static TaskHandle_t panel_handle, temp_handle;
static XGpio inputs, display;

/* Segment bits: 0..6 = a..g, 7 = decimal point (seg7_scan.v inverts for the board). */
static const uint8_t hex_glyph[16] = {
    0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07,
    0x7F, 0x6F, 0x77, 0x7C, 0x39, 0x5E, 0x79, 0x71,
};
#define GLYPH_BLANK  0x00u
#define GLYPH_MINUS  0x40u
#define GLYPH_DOT    0x80u
#define GLYPH_t      0x78u
#define GLYPH_C      0x39u
#define GLYPH_DEGREE 0x63u
#define GLYPH_n      0x54u
#define GLYPH_o      0x5Cu
#define GLYPH_I      0x06u
#define GLYPH_P      0x73u
#define GLYPH_S      0x6Du

typedef struct {
    uint8_t glyph[16];
    unsigned count;
} text_t;

static void put(text_t *text, uint8_t glyph)
{
    if (text->count < sizeof text->glyph) text->glyph[text->count++] = glyph;
}
/* A '.' shares the previous digit's decimal point instead of taking a digit. */
static void dot(text_t *text)
{
    if (text->count) text->glyph[text->count - 1] |= GLYPH_DOT;
    else put(text, GLYPH_DOT);
}
static void put_decimal(text_t *text, uint32_t value, unsigned min_digits)
{
    uint8_t digits[10];
    unsigned n = 0;
    do { digits[n++] = (uint8_t)(value % 10u); value /= 10u; } while (value && n < sizeof digits);
    while (n < min_digits) digits[n++] = 0;
    while (n) put(text, hex_glyph[digits[--n]]);
}

/* Shows text right-aligned; longer text scrolls left with a three-digit gap. */
static void show(const text_t *text, int enabled)
{
    uint8_t cell[8];
    if (!enabled) {
        for (unsigned i = 0; i < 8; ++i) cell[i] = GLYPH_BLANK;
    } else if (text->count <= 8) {
        for (unsigned i = 0; i < 8; ++i)
            cell[i] = i < 8 - text->count ? GLYPH_BLANK : text->glyph[i - (8 - text->count)];
    } else {
        const unsigned length = text->count + 3;
        const unsigned start = (unsigned)(xTaskGetTickCount() / pdMS_TO_TICKS(SCROLL_MS)) % length;
        for (unsigned i = 0; i < 8; ++i) {
            const unsigned k = (start + i) % length;
            cell[i] = k < text->count ? text->glyph[k] : GLYPH_BLANK;
        }
    }
    /* cell[0] is the leftmost digit (AN[7]); channel 1 holds digits 3..0. */
    uint32_t low = 0, high = 0;
    for (unsigned i = 0; i < 4; ++i) {
        high |= (uint32_t)cell[i] << (8 * (3 - i));
        low |= (uint32_t)cell[4 + i] << (8 * (3 - i));
    }
    XGpio_DiscreteWrite(&display, 1, low);
    XGpio_DiscreteWrite(&display, 2, high);
}

static void render(unsigned page, text_t *text)
{
    text->count = 0;
    switch (page) {
    case PAGE_IP: {
        const uint32_t ip = net_address();   /* network byte order: first octet in the low byte */
        if (!ip) {
            put(text, GLYPH_n); put(text, GLYPH_o); put(text, GLYPH_BLANK);
            put(text, GLYPH_I); put(text, GLYPH_P);
            break;
        }
        for (unsigned octet = 0; octet < 4; ++octet) {
            put_decimal(text, (ip >> (8 * octet)) & 0xFFu, 1);
            if (octet < 3) dot(text);
        }
        break;
    }
    case PAGE_TEMP: {
        const int32_t centi = temp_centi;
        put(text, GLYPH_t);
        if (centi == TEMP_INVALID) {
            for (unsigned i = 0; i < 4; ++i) put(text, GLYPH_MINUS);
            break;
        }
        const uint32_t magnitude = (uint32_t)(centi < 0 ? -centi : centi);
        put(text, centi < 0 ? GLYPH_MINUS : GLYPH_BLANK);
        put_decimal(text, magnitude / 100u, 1);
        dot(text);
        put_decimal(text, magnitude % 100u, 2);
        put(text, GLYPH_DEGREE);
        put(text, GLYPH_C);
        break;
    }
    case PAGE_UPTIME: {
        /* HHHH.MM.SS: hours, minutes and seconds since boot. */
        const uint32_t seconds = (uint32_t)(xTaskGetTickCount() / configTICK_RATE_HZ);
        const uint32_t hours = seconds / 3600u;
        put_decimal(text, hours > 9999u ? 9999u : hours, 1);
        dot(text);
        put_decimal(text, (seconds / 60u) % 60u, 2);
        dot(text);
        put_decimal(text, seconds % 60u, 2);
        break;
    }
    default: {
        const uint32_t switches = panel_switches;
        put(text, GLYPH_S);
        put(text, GLYPH_BLANK);
        put(text, GLYPH_BLANK);
        put(text, GLYPH_BLANK);
        for (int shift = 12; shift >= 0; shift -= 4) put(text, hex_glyph[(switches >> shift) & 0xFu]);
        break;
    }
    }
}

/* Level interrupt from the GPIO: acknowledge it in the GPIO, then hand off. */
static void panel_isr(void *unused)
{
    (void)unused;
    BaseType_t woken = pdFALSE;
    ++panel_irqs;
    XGpio_InterruptClear(&inputs, XGPIO_IR_MASK);
    vTaskNotifyGiveFromISR(panel_handle, &woken);
    portYIELD_FROM_ISR(woken);
}

static void panel_task(void *unused)
{
    (void)unused;
    if (XGpio_Initialize(&inputs, XPAR_AXI_GPIO_PANEL_DEVICE_ID) != XST_SUCCESS ||
        XGpio_Initialize(&display, XPAR_AXI_GPIO_SEG_DEVICE_ID) != XST_SUCCESS ||
        xPortInstallInterruptHandler(XPAR_INTC_0_GPIO_1_VEC_ID, panel_isr, NULL) != pdPASS) {
        xSemaphoreTake(uart_mutex, portMAX_DELAY);
        xil_printf("panel: GPIO/interrupt setup failed; panel disabled\r\n");
        xSemaphoreGive(uart_mutex);
        panel_running = 0;
        vTaskDelete(NULL);
    }
    XGpio_InterruptEnable(&inputs, XGPIO_IR_CH1_MASK | XGPIO_IR_CH2_MASK);
    XGpio_InterruptGlobalEnable(&inputs);
    vPortEnableInterrupt(XPAR_INTC_0_GPIO_1_VEC_ID);

    unsigned page = PAGE_IP;
    int enabled = 1;
    uint32_t buttons = XGpio_DiscreteRead(&inputs, 2) & 0x1Fu;
    text_t text;
    for (;;) {
        /* Woken by a switch/button edge, or after REDRAW_MS for the clock and scrolling. */
        if (ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(REDRAW_MS))) {
            /* Contacts bounce for a few ms: wait, then drop the notifications the bounce caused. */
            vTaskDelay(pdMS_TO_TICKS(DEBOUNCE_MS));
            (void)ulTaskNotifyTake(pdTRUE, 0);
        }
        panel_switches = XGpio_DiscreteRead(&inputs, 1) & 0xFFFFu;
        const uint32_t now = XGpio_DiscreteRead(&inputs, 2) & 0x1Fu;
        const uint32_t pressed = now & ~buttons;
        buttons = now;
        if (pressed) {
            ++panel_presses;
            if (pressed & PANEL_BTN_R) page = (page + 1u) % PAGE_COUNT;
            if (pressed & PANEL_BTN_L) page = (page + PAGE_COUNT - 1u) % PAGE_COUNT;
            if (pressed & PANEL_BTN_C) page = PAGE_IP;
            if (pressed & PANEL_BTN_D) enabled = !enabled;
        }
        render(page, &text);
        show(&text, enabled);
    }
}

/* AXI IIC (PG090) registers, driven directly in dynamic mode. The BSP's
 * polled xiic_l.c helpers busy-wait without timeouts and, on this board,
 * stalled forever waiting for a START that never came; this version bounds
 * every wait and sleeps between polls so lower-priority tasks keep running. */
#define IIC_BASE        XPAR_AXI_IIC_0_BASEADDR
#define IIC_ISR         0x020u
#define IIC_SOFTR       0x040u
#define IIC_CR          0x100u
#define IIC_SR          0x104u
#define IIC_TX_FIFO     0x108u
#define IIC_RX_FIFO     0x10Cu
#define IIC_RX_PIRQ     0x120u
#define IIC_ISR_TX_ERR  0x02u      /* master: no ACK from the slave */
#define IIC_SR_BB       0x04u      /* bus busy */
#define IIC_SR_RX_EMPTY 0x40u
#define IIC_TX_START    0x100u
#define IIC_TX_STOP     0x200u
#define IIC_TIMEOUT_MS  20u

enum { I2C_OK = 0, I2C_BUSY = 1, I2C_NACK = 2, I2C_TIMEOUT = 3 };
static volatile uint32_t temp_last_error;

/* One transaction: START, address+W, register, repeated START, address+R,
 * then the count with STOP so the controller NACKs the last byte itself. */
static int adt7420_read(uint8_t reg, uint8_t *data, unsigned count)
{
    Xil_Out32(IIC_BASE + IIC_SOFTR, 0xAu);           /* reset the controller and both FIFOs */
    Xil_Out32(IIC_BASE + IIC_RX_PIRQ, count - 1u);
    Xil_Out32(IIC_BASE + IIC_CR, 0x1u);              /* enable only: dynamic mode drives MSMS */
    TickType_t start = xTaskGetTickCount();
    while (Xil_In32(IIC_BASE + IIC_SR) & IIC_SR_BB) {
        if (xTaskGetTickCount() - start > pdMS_TO_TICKS(IIC_TIMEOUT_MS)) return I2C_BUSY;
        vTaskDelay(1);
    }
    Xil_Out32(IIC_BASE + IIC_ISR, Xil_In32(IIC_BASE + IIC_ISR));   /* toggle-on-write: clear all */
    Xil_Out32(IIC_BASE + IIC_TX_FIFO, IIC_TX_START | (ADT7420_ADDRESS << 1));
    Xil_Out32(IIC_BASE + IIC_TX_FIFO, reg);
    Xil_Out32(IIC_BASE + IIC_TX_FIFO, IIC_TX_START | (ADT7420_ADDRESS << 1) | 1u);
    Xil_Out32(IIC_BASE + IIC_TX_FIFO, IIC_TX_STOP | count);
    start = xTaskGetTickCount();
    for (unsigned i = 0; i < count; ++i) {
        while (Xil_In32(IIC_BASE + IIC_SR) & IIC_SR_RX_EMPTY) {
            if (Xil_In32(IIC_BASE + IIC_ISR) & IIC_ISR_TX_ERR) return I2C_NACK;
            if (xTaskGetTickCount() - start > pdMS_TO_TICKS(IIC_TIMEOUT_MS)) return I2C_TIMEOUT;
            vTaskDelay(1);
        }
        data[i] = (uint8_t)Xil_In32(IIC_BASE + IIC_RX_FIFO);
    }
    return I2C_OK;
}

static void temp_task(void *unused)
{
    (void)unused;
    uint8_t id = 0;
    const int status = adt7420_read(ADT7420_ID, &id, 1);
    const int found = status == I2C_OK && id == ADT7420_ID_VALUE;
    xSemaphoreTake(uart_mutex, portMAX_DELAY);
    if (found) xil_printf("panel: ADT7420 ID=%02x at I2C 0x%02x\r\n", id, ADT7420_ADDRESS);
    else xil_printf("panel: ADT7420 not found (status=%d ID=%02x); temperature disabled\r\n", status, id);
    xSemaphoreGive(uart_mutex);
    if (!found) {
        temp_running = 0;
        vTaskDelete(NULL);
    }
    TickType_t wake = xTaskGetTickCount();
    for (;;) {
        uint8_t raw[2];
        const int status = adt7420_read(ADT7420_TEMP, raw, 2);
        if (status == I2C_OK) {
            /* Default 13-bit mode: bits 15..3, 0.0625 C per LSB, two's complement. */
            const int16_t value = (int16_t)(((uint16_t)raw[0] << 8) | raw[1]);
            temp_centi = ((int32_t)value >> 3) * 25 / 4;
        } else {
            ++temp_errors;
            temp_last_error = (uint32_t)status;
        }
        vTaskDelayUntil(&wake, pdMS_TO_TICKS(1000));
    }
}

BaseType_t panel_start(UBaseType_t priority, TaskHandle_t *panel, TaskHandle_t *temp)
{
    panel_running = temp_running = 1;
    if (xTaskCreate(panel_task, "panel", configMINIMAL_STACK_SIZE * 2, NULL, priority, &panel_handle) != pdPASS ||
        xTaskCreate(temp_task, "temp", configMINIMAL_STACK_SIZE * 2, NULL, priority, &temp_handle) != pdPASS)
        return pdFAIL;
    *panel = panel_handle;
    *temp = temp_handle;
    return pdPASS;
}

unsigned panel_stack_free(void)
{
    return panel_running ? (unsigned)uxTaskGetStackHighWaterMark(panel_handle) : 0u;
}

unsigned temp_stack_free(void)
{
    return temp_running ? (unsigned)uxTaskGetStackHighWaterMark(temp_handle) : 0u;
}

void panel_print_status(void)
{
    const int32_t centi = temp_centi;
    if (centi == TEMP_INVALID) {
        xil_printf(" temp=none");
    } else {
        const uint32_t magnitude = (uint32_t)(centi < 0 ? -centi : centi);
        xil_printf(" temp=%s%u.%02uC", centi < 0 ? "-" : "", magnitude / 100u, magnitude % 100u);
    }
    xil_printf(" temp_err=%u/%u sw=%04x btn_presses=%u btn_irqs=%u",
               temp_errors, temp_last_error, panel_switches, panel_presses, panel_irqs);
}
