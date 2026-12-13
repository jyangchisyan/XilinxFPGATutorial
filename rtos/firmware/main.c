/*
 * FreeRTOS on MicroBlaze (Nexys A7-100T).
 *
 * Three tasks show what an RTOS adds over the bare-metal busy loop:
 *   blink   (priority 4) toggles LED[0] every 500 ms with vTaskDelayUntil().
 *   monitor (priority 2) prints status once per second and judges the self-test.
 *   ddr     (priority 1) tests DDR2 forever without ever blocking.
 * The DDR task never yields, yet blink and monitor stay on time: the tick
 * interrupt from the AXI Timer preempts it. Failures travel from the DDR task
 * to the monitor through a queue; UART output is serialised with a mutex.
 *
 * net.c adds lwIP in socket mode (tcpip thread 3, net and rx threads 2):
 * DHCP, ping and a UDP echo on port 5001, running alongside the tasks above.
 *
 * panel.c adds the board panel (panel and temp, priority 2): switches and
 * buttons on a GPIO interrupt, the 7-segment display and the ADT7420 sensor.
 */
#include <stdint.h>
#include <string.h>
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "semphr.h"
#include "xil_io.h"
#include "xil_printf.h"
#include "xparameters.h"
#include "net.h"
#include "panel.h"

#define LED_DATA_REG      XPAR_AXI_GPIO_0_BASEADDR
#define DDR_BASE          0x80000000u
#define DDR_WINDOW_BYTES  (1024u * 1024u)
#define DDR_CHUNK_BYTES   (64u * 1024u)
#define BLINK_PERIOD_MS   500u
#define MONITOR_PERIOD_MS 1000u
#define SELFTEST_SECONDS  10u

#define STATUS_RUNNING 1u
#define STATUS_PASS    2u
#define STATUS_FAIL    0xDEADu

typedef struct {
    uint32_t address;
    uint32_t expected;
    uint32_t observed;
} ddr_failure_t;

/* Read these over JTAG (mdm) when the UART is not connected. */
volatile uint32_t rtos_status = STATUS_RUNNING;
volatile uint32_t blink_toggles;
volatile uint32_t ddr_passes;
volatile uint32_t ddr_failures;

static QueueHandle_t failure_queue;
SemaphoreHandle_t uart_mutex;
static TaskHandle_t blink_handle, monitor_handle, ddr_handle, net_handle, panel_handle, temp_handle;

static void halt(const char *reason)
{
    rtos_status = STATUS_FAIL;
    taskDISABLE_INTERRUPTS();
    xil_printf("\r\nRTOS_FATAL: %s\r\n", reason);
    for (;;) {
    }
}

static void blink_task(void *unused)
{
    (void)unused;
    TickType_t wake = xTaskGetTickCount();
    uint32_t led = 0;
    for (;;) {
        /* Absolute deadlines: a late wake-up does not shift later periods. */
        vTaskDelayUntil(&wake, pdMS_TO_TICKS(BLINK_PERIOD_MS));
        led ^= 1u;
        Xil_Out32(LED_DATA_REG, led);
        blink_toggles++;
    }
}

static uint32_t ddr_pattern(uint32_t address, uint32_t seed)
{
    return address ^ seed ^ (address << 13);
}

static void ddr_task(void *unused)
{
    (void)unused;
    uint32_t chunk = 0;
    for (;;) {
        const uint32_t seed = 0x9E3779B9u * (ddr_passes + 1u);
        volatile uint32_t *const base = (volatile uint32_t *)(DDR_BASE + chunk * DDR_CHUNK_BYTES);
        const uint32_t words = DDR_CHUNK_BYTES / sizeof(uint32_t);
        for (uint32_t inverted = 0; inverted < 2; inverted++) {
            const uint32_t flip = inverted ? 0xFFFFFFFFu : 0u;
            for (uint32_t i = 0; i < words; i++) {
                base[i] = ddr_pattern((uint32_t)&base[i], seed) ^ flip;
            }
            for (uint32_t i = 0; i < words; i++) {
                const uint32_t expected = ddr_pattern((uint32_t)&base[i], seed) ^ flip;
                const uint32_t observed = base[i];
                if (observed != expected) {
                    ddr_failure_t failure = {(uint32_t)&base[i], expected, observed};
                    ddr_failures++;
                    /* Never block here: if the queue is full the counter still records it. */
                    (void)xQueueSend(failure_queue, &failure, 0);
                }
            }
        }
        chunk = (chunk + 1u) % (DDR_WINDOW_BYTES / DDR_CHUNK_BYTES);
        ddr_passes++;
        if (chunk == 0 && ddr_passes == DDR_WINDOW_BYTES / DDR_CHUNK_BYTES) {
            /* Shared UART: the mutex keeps this line from interleaving with the monitor. */
            xSemaphoreTake(uart_mutex, portMAX_DELAY);
            xil_printf("ddr: first full 1 MiB sweep done at tick %u\r\n", (unsigned)xTaskGetTickCount());
            xSemaphoreGive(uart_mutex);
        }
        /* No vTaskDelay(): this task is deliberately CPU-bound. */
    }
}

static void monitor_task(void *unused)
{
    (void)unused;
    TickType_t wake = xTaskGetTickCount();
    const TickType_t start = wake;
    const uint32_t start_toggles = blink_toggles;
    uint32_t seconds = 0;
    for (;;) {
        vTaskDelayUntil(&wake, pdMS_TO_TICKS(MONITOR_PERIOD_MS));
        seconds++;
        ddr_failure_t failure;
        xSemaphoreTake(uart_mutex, portMAX_DELAY);
        while (xQueueReceive(failure_queue, &failure, 0) == pdPASS) {
            xil_printf("DDR_FAIL addr=%08x expected=%08x observed=%08x\r\n",
                       failure.address, failure.expected, failure.observed);
        }
        const uint32_t elapsed_ms = (uint32_t)((xTaskGetTickCount() - start) * portTICK_PERIOD_MS);
        xil_printf("t=%5u ms led_toggles=%u ddr_passes=%u ddr_fail=%u heap_free=%u "
                   "stack_free(words) blink=%u monitor=%u ddr=%u net=%u panel=%u temp=%u "
                   "net_stage=%x udp_rx=%u udp_tx=%u udp_drop=%u",
                   elapsed_ms, blink_toggles - start_toggles, ddr_passes, ddr_failures,
                   (unsigned)xPortGetFreeHeapSize(),
                   (unsigned)uxTaskGetStackHighWaterMark(blink_handle),
                   (unsigned)uxTaskGetStackHighWaterMark(monitor_handle),
                   (unsigned)uxTaskGetStackHighWaterMark(ddr_handle),
                   /* net deletes itself if the link never comes up. */
                   net_stage == NET_STAGE_FAILED ? 0u : (unsigned)uxTaskGetStackHighWaterMark(net_handle),
                   panel_stack_free(), temp_stack_free(),
                   (unsigned)net_stage, udp_rx, udp_tx, udp_dropped);
        panel_print_status();
        xil_printf("\r\n");
        net_report(seconds);
        if (seconds == SELFTEST_SECONDS) {
            /* blink runs on 500 ms deadlines: exactly two toggles per second, +/-1 at the edges. */
            const int32_t expected = (int32_t)(SELFTEST_SECONDS * 1000u / BLINK_PERIOD_MS);
            const int32_t delta = (int32_t)(blink_toggles - start_toggles) - expected;
            const int timing_ok = delta >= -1 && delta <= 1;
            const int ddr_ok = ddr_passes > 0 && ddr_failures == 0;
            rtos_status = timing_ok && ddr_ok ? STATUS_PASS : STATUS_FAIL;
            xil_printf("RTOS_SELFTEST %s: blink=%s (delta %d) ddr=%s preemption=%s\r\n",
                       rtos_status == STATUS_PASS ? "PASS" : "FAIL",
                       timing_ok ? "ok" : "late", (int)delta, ddr_ok ? "ok" : "fail",
                       ddr_passes > 0 && timing_ok ? "ok" : "fail");
        }
        xSemaphoreGive(uart_mutex);
    }
}

void vApplicationStackOverflowHook(TaskHandle_t task, char *name)
{
    (void)task;
    (void)name;
    halt("stack overflow");
}

void vApplicationMallocFailedHook(void)
{
    halt("FreeRTOS heap exhausted");
}

/* lwIP's heap and pools are linked into DDR2 (lscript.ld); crt0 only clears BRAM .bss. */
extern uint8_t __ddr_bss_start[], __ddr_bss_end[];

int main(void)
{
    memset(__ddr_bss_start, 0, (size_t)(__ddr_bss_end - __ddr_bss_start));
    xil_printf("\r\n=== FreeRTOS %s on MicroBlaze, tick %u Hz ===\r\n",
               tskKERNEL_VERSION_NUMBER, (unsigned)configTICK_RATE_HZ);
    failure_queue = xQueueCreate(8, sizeof(ddr_failure_t));
    uart_mutex = xSemaphoreCreateMutex();
    if (failure_queue == NULL || uart_mutex == NULL ||
        xTaskCreate(blink_task, "blink", configMINIMAL_STACK_SIZE, NULL, 4, &blink_handle) != pdPASS ||
        xTaskCreate(monitor_task, "monitor", configMINIMAL_STACK_SIZE * 4, NULL, 2, &monitor_handle) != pdPASS ||
        xTaskCreate(ddr_task, "ddr", configMINIMAL_STACK_SIZE * 2, NULL, 1, &ddr_handle) != pdPASS ||
        net_start(2, &net_handle) != pdPASS ||
        panel_start(2, &panel_handle, &temp_handle) != pdPASS) {
        halt("cannot create RTOS objects");
    }
    xil_printf("tasks: blink(4) tcpip(3) net(2) rx(2) monitor(2) panel(2) temp(2) ddr(1); self-test verdict after %u s\r\n",
               SELFTEST_SECONDS);
    vTaskStartScheduler();
    halt("scheduler returned");
    return 0;
}
