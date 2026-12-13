#ifndef RTOS_NET_H
#define RTOS_NET_H
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"
#include "semphr.h"

#define NET_UDP_PORT      5001u
#define NET_PHY_ADDR      1u
/* DDR2 layout: 0x80000000-0x800FFFFF is the ddr task's test window,
 * 0x80100000-0x80FFFFFF holds lwIP's heap and pools (lscript.ld),
 * 0x81000000- is the UDP receive ring below. */
#define NET_RX_BASE       0x81000000u
#define NET_RX_SLOT_BYTES 2048u
#define NET_RX_SLOT_COUNT 512u
#define NET_UDP_MAX       1472u

#define NET_STAGE_PHY     1u   /* MDIO, waiting for 100M full-duplex link */
#define NET_STAGE_DHCP    2u   /* lwIP up, waiting for a DHCP lease */
#define NET_STAGE_READY   3u   /* address bound, UDP echo serving */
#define NET_STAGE_FAILED  0xDEADu

/* Read over JTAG when the UART is not connected. */
extern volatile uint32_t net_stage, udp_rx, udp_tx, udp_dropped;

/* Shared UART lock, owned by main.c. */
extern SemaphoreHandle_t uart_mutex;

/* Creates the network task. It never blocks the RTOS self-test: if the PHY
 * has no link, it reports and deletes itself while the other tasks run on. */
BaseType_t net_start(UBaseType_t priority, TaskHandle_t *handle);

/* Called by the monitor once per second with uart_mutex held: prints address
 * changes and a reminder while no DHCP lease has been obtained. */
void net_report(uint32_t seconds);

/* Current IPv4 address in network byte order (first octet in the low byte),
 * 0 until DHCP binds. A single aligned word read, safe from any task. */
uint32_t net_address(void);

#endif
