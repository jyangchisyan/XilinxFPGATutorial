#ifndef NET_CONFIG_H
#define NET_CONFIG_H
#ifndef NET_USE_DHCP
#define NET_USE_DHCP 1
#endif
#ifndef NET_PHY_LOOPBACK_TEST
#define NET_PHY_LOOPBACK_TEST 0
#endif
/* Used only when NET_USE_DHCP is 0. */
#define NET_IP_A 192
#define NET_IP_B 168
#define NET_IP_C 1
#define NET_IP_D 10
#define NET_UDP_PORT 5001
#define NET_PHY_ADDR 1
#define DDR_BASE_ADDR 0x80000000u
#define DDR_TOTAL_BYTES 0x08000000u
#define DDR_TEST_BYTES 0x00100000u
#define DDR_RX_BASE 0x81000000u
#define DDR_RX_SLOT_BYTES 2048u
#define DDR_RX_SLOT_COUNT 512u
#define UDP_MAX_PAYLOAD 1472u
#endif
