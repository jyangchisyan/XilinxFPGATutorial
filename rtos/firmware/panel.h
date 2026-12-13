#ifndef RTOS_PANEL_H
#define RTOS_PANEL_H
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"

/* Board panel: SW[15:0], BTN C/U/L/R/D, the eight-digit 7-segment display and
 * the ADT7420 temperature sensor.
 *
 *   panel (priority 2) sleeps until the button/switch GPIO interrupt gives it a
 *         task notification, debounces, then redraws the display. A 100 ms
 *         timeout also redraws, for the clock and for scrolling.
 *   temp  (priority 2) reads the ADT7420 over polled I2C once a second.
 *
 * Buttons: R = next page, L = previous page, C = back to the IP page,
 *          D = display off/on. Pages: IP address, temperature, uptime, switches. */

#define PANEL_BTN_C 0x01u
#define PANEL_BTN_U 0x02u
#define PANEL_BTN_L 0x04u
#define PANEL_BTN_R 0x08u
#define PANEL_BTN_D 0x10u

#define TEMP_INVALID INT32_MIN

/* Read over JTAG when the UART is not connected. */
extern volatile uint32_t panel_switches, panel_presses, panel_irqs;
extern volatile int32_t temp_centi;          /* degrees C x 100, TEMP_INVALID until read */

BaseType_t panel_start(UBaseType_t priority, TaskHandle_t *panel, TaskHandle_t *temp);
/* Lowest free stack of each task in words, 0 once it has deleted itself. */
unsigned panel_stack_free(void);
unsigned temp_stack_free(void);
/* Appends " temp=... sw=... btn=..." to the monitor line; caller holds uart_mutex. */
void panel_print_status(void);

#endif
