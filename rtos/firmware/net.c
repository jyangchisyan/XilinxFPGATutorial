/*
 * Network side of the FreeRTOS image: lwIP in socket (SOCKET_API) mode.
 *
 * Threads, highest priority first (main.c owns blink 4, monitor 2, ddr 1):
 *   tcpip  (3) lwIP core: ARP, DHCP, ICMP, UDP and all lwIP timers.
 *   net    (2) PHY bring-up, then a blocking UDP echo server on port 5001.
 *   rx     (2) xemacif_input_thread: moves frames queued by the MAC ISR into lwIP.
 * The MAC interrupt only queues a pbuf and gives a semaphore; protocol work
 * happens in tasks, so the CPU-bound ddr task is preempted, never starved of
 * correctness, and blink keeps its 1 Hz deadline.
 *
 * Each UDP payload is received straight into a DDR2 ring slot and sent back
 * from that slot, as in network/, so the echo also exercises DDR2.
 */
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"
#include "semphr.h"
#include "xparameters.h"
#include "xil_printf.h"
#include "xemaclite.h"
#include "xintc_l.h"
#include "lwip/init.h"
#include "lwip/tcpip.h"
#include "lwip/dhcp.h"
#include "lwip/sockets.h"
#include "netif/xadapter.h"
#include "netif/xemacliteif.h"
#include "net.h"
#include "panel.h"

#if !LWIP_DHCP || !LWIP_SOCKET || NO_SYS
#error "BSP must be lwIP SOCKET_API with DHCP (rtos/scripts/create_bsp.tcl)"
#endif

volatile uint32_t net_stage, udp_rx, udp_tx, udp_dropped;

static struct netif interface;

/* Diagnostics, as in network/: what reaches the MAC driver and what comes back. */
volatile uint32_t eth_tx_calls, eth_tx_errors, eth_rx_frames, dhcp_tx, dhcp_rx, mac_irqs;
static netif_input_fn lwip_input;
static netif_linkoutput_fn lwip_linkoutput;
static XEmacLite *lwip_mac;

/* Inspect only Ethernet/IPv4/UDP ports; never consume or modify the pbuf. */
static void count_dhcp(struct pbuf *packet, int transmit)
{
    uint8_t h[42];
    if (pbuf_copy_partial(packet, h, sizeof h, 0) != sizeof h ||
        h[12] != 0x08 || h[13] != 0x00 || h[14] != 0x45 || h[23] != 17) return;
    const unsigned source = ((unsigned)h[34] << 8) | h[35];
    const unsigned destination = ((unsigned)h[36] << 8) | h[37];
    if (transmit && source == 68 && destination == 67) ++dhcp_tx;
    if (!transmit && source == 67 && destination == 68) ++dhcp_rx;
}
static err_t counting_input(struct pbuf *packet, struct netif *netif)
{
    ++eth_rx_frames;
    count_dhcp(packet, 0);
    return lwip_input(packet, netif);
}
static err_t counting_output(struct netif *netif, struct pbuf *packet)
{
    ++eth_tx_calls;
    count_dhcp(packet, 1);
    const err_t result = lwip_linkoutput(netif, packet);
    if (result != ERR_OK) ++eth_tx_errors;
    return result;
}
static void counting_mac_irq(void *instance)
{
    ++mac_irqs;
    XEmacLite_InterruptHandler(instance);
}
static XEmacLite mdio;   /* MDIO only; lwIP owns its own instance of the same MAC. */
static uint32_t reported_ip;

static void locked_print(const char *text)
{
    xSemaphoreTake(uart_mutex, portMAX_DELAY);
    xil_printf("%s", text);
    xSemaphoreGive(uart_mutex);
}

/* LAN8720A: advertise only 100BASE-TX full duplex; the RMII adapter is fixed at 100 Mb/s. */
static int phy_start(void)
{
    uint16_t id1, id2, status = 0, partner = 0;
    if (XEmacLite_Initialize(&mdio, XPAR_AXI_ETHERNETLITE_0_DEVICE_ID) != XST_SUCCESS) return 0;
    vTaskDelay(pdMS_TO_TICKS(100));
    if (XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 2, &id1) != XST_SUCCESS ||
        XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 3, &id2) != XST_SUCCESS) return 0;
    xSemaphoreTake(uart_mutex, portMAX_DELAY);
    xil_printf("net: PHY ID=%04x:%04x\r\n", id1, id2);
    xSemaphoreGive(uart_mutex);
    if (id1 != 0x0007 || (id2 & 0xfff0) != 0xc0f0) return 0;
    if (XEmacLite_PhyWrite(&mdio, NET_PHY_ADDR, 4, 0x0101) != XST_SUCCESS ||
        XEmacLite_PhyWrite(&mdio, NET_PHY_ADDR, 0, 0x1200) != XST_SUCCESS) return 0;
    for (unsigned i = 0; i < 150; ++i) {
        /* BMSR link status latches low: read twice for the current state. */
        if (XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 1, &status) != XST_SUCCESS ||
            XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 1, &status) != XST_SUCCESS) return 0;
        if ((status & 0x0024) == 0x0024) {
            if (XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 5, &partner) != XST_SUCCESS) return 0;
            return (partner & 0x0100) != 0;
        }
        vTaskDelay(pdMS_TO_TICKS(100));   /* Other tasks run while the link trains. */
    }
    xSemaphoreTake(uart_mutex, portMAX_DELAY);
    xil_printf("net: PHY link timeout, BMSR=%04x\r\n", status);
    xSemaphoreGive(uart_mutex);
    return 0;
}

typedef struct {
    SemaphoreHandle_t done;
    int ok;
} setup_t;

/* Runs in the tcpip thread, so every netif call below holds lwIP's core context. */
static void interface_setup(void *arg)
{
    setup_t *setup = arg;
    unsigned char mac[6] = {0x02, 0, 0, 0, 0, 0x10};
    /* xemac_add() enables the MAC interrupt before it creates the receive
     * semaphore and queue. A frame in that window would reach an ISR with no
     * semaphore to give. xemac_add() also takes lwIP's mem_mutex, so neither
     * a critical section nor vTaskSuspendAll() may wrap it (FreeRTOS asserts
     * on a blocking take while the scheduler is suspended). Instead gate the
     * INTC's output: the scheduler keeps running, no IRQ reaches the CPU, and
     * a tick that falls in this short window is delivered once ME returns. */
    XIntc_MasterDisable(XPAR_AXI_INTC_0_BASEADDR);
    struct netif *added = xemac_add(&interface, NULL, NULL, NULL, mac, XPAR_AXI_ETHERNETLITE_0_BASEADDR);
    XIntc_MasterEnable(XPAR_AXI_INTC_0_BASEADDR);
    setup->ok = added != NULL;
    if (setup->ok) {
        lwip_input = interface.input;
        lwip_linkoutput = interface.linkoutput;
        interface.input = counting_input;
        interface.linkoutput = counting_output;
        lwip_mac = ((xemacliteif_s *)((struct xemac_s *)interface.state)->state)->instance;
        XIntc_RegisterHandler(XPAR_AXI_INTC_0_BASEADDR, XPAR_INTC_0_EMACLITE_0_VEC_ID,
                              counting_mac_irq, lwip_mac);
        netif_set_default(&interface);
        netif_set_up(&interface);
        /* With NO_SYS=0 the tcpip thread runs the DHCP and ARP timers itself. */
        setup->ok = dhcp_start(&interface) == ERR_OK;
    }
    xSemaphoreGive(setup->done);
}

/* Writes "TEMP 25.43 C\n" (or "TEMP none\n") and returns its length. */
static int temperature_reply(uint8_t *out)
{
    static const char none[] = "TEMP none\n";
    const int32_t centi = temp_centi;
    if (centi == TEMP_INVALID) {
        memcpy(out, none, sizeof none - 1);
        return (int)sizeof none - 1;
    }
    uint32_t magnitude = (uint32_t)(centi < 0 ? -centi : centi);
    char digits[12];
    int n = 0, length = 0;
    memcpy(out, "TEMP ", 5);
    length = 5;
    if (centi < 0) out[length++] = '-';
    uint32_t whole = magnitude / 100u;
    do { digits[n++] = (char)('0' + whole % 10u); whole /= 10u; } while (whole);
    while (n) out[length++] = (uint8_t)digits[--n];
    out[length++] = '.';
    out[length++] = (uint8_t)('0' + (magnitude / 10u) % 10u);
    out[length++] = (uint8_t)('0' + magnitude % 10u);
    memcpy(out + length, " C\n", 3);
    return length + 3;
}

static void udp_echo(void)
{
    int sock = lwip_socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in local = {0};
    local.sin_family = AF_INET;
    local.sin_port = lwip_htons(NET_UDP_PORT);
    local.sin_addr.s_addr = lwip_htonl(INADDR_ANY);
    if (sock < 0 || lwip_bind(sock, (struct sockaddr *)&local, sizeof local) < 0) {
        locked_print("net: UDP socket/bind failed\r\n");
        net_stage = NET_STAGE_FAILED;
        return;
    }
    uint32_t slot_index = 0;
    for (;;) {
        volatile uint32_t *slot = (volatile uint32_t *)(NET_RX_BASE + slot_index * NET_RX_SLOT_BYTES);
        uint8_t *payload = (uint8_t *)slot + 8;
        struct sockaddr_in peer;
        socklen_t peer_len = sizeof peer;
        /* Blocks this task only; the scheduler runs everything else meanwhile. */
        int length = lwip_recvfrom(sock, payload, NET_UDP_MAX, 0, (struct sockaddr *)&peer, &peer_len);
        if (length < 0) { ++udp_dropped; continue; }
        slot[0] = udp_rx;
        slot[1] = (uint32_t)length;
        ++udp_rx;
        slot_index = (slot_index + 1u) % NET_RX_SLOT_COUNT;
        /* The exact 5-byte query "TEMP?" gets the ADT7420 reading; anything else is echoed. */
        if (length == 5 && memcmp(payload, "TEMP?", 5) == 0) length = temperature_reply(payload);
        /* Echo FROM the DDR2 slot, not from an lwIP buffer. */
        if (lwip_sendto(sock, payload, (size_t)length, 0, (struct sockaddr *)&peer, peer_len) == length) ++udp_tx;
        else ++udp_dropped;
    }
}

static void net_task(void *unused)
{
    (void)unused;
    net_stage = NET_STAGE_PHY;
    if (!phy_start()) {
        locked_print("net: no 100M full-duplex link; network disabled, RTOS tasks continue\r\n");
        net_stage = NET_STAGE_FAILED;
        vTaskDelete(NULL);
    }
    locked_print("net: PHY LINK 100 Mb/s full duplex\r\n");
    /* Xilinx's lwip_init() starts the tcpip thread (priority 3) and waits for it. */
    lwip_init();
    setup_t setup = {xSemaphoreCreateBinary(), 0};
    if (setup.done == NULL || tcpip_callback(interface_setup, &setup) != ERR_OK) {
        locked_print("net: lwIP setup could not be queued\r\n");
        net_stage = NET_STAGE_FAILED;
        vTaskDelete(NULL);
    }
    xSemaphoreTake(setup.done, portMAX_DELAY);
    vSemaphoreDelete(setup.done);
    if (!setup.ok) {
        locked_print("net: lwIP interface/DHCP start failed\r\n");
        net_stage = NET_STAGE_FAILED;
        vTaskDelete(NULL);
    }
    if (sys_thread_new("rx", (void (*)(void *))xemacif_input_thread, &interface,
                       configMINIMAL_STACK_SIZE * 2, DEFAULT_THREAD_PRIO) == NULL) {
        locked_print("net: cannot create rx thread\r\n");
        net_stage = NET_STAGE_FAILED;
        vTaskDelete(NULL);
    }
    net_stage = NET_STAGE_DHCP;
    locked_print("net: DHCP started; waiting for a lease (no static fallback)\r\n");
    udp_echo();
    vTaskDelete(NULL);
}

BaseType_t net_start(UBaseType_t priority, TaskHandle_t *handle)
{
    return xTaskCreate(net_task, "net", configMINIMAL_STACK_SIZE * 4, NULL, priority, handle);
}

static void print_ipv4(uint32_t network_order)
{
    ip4_addr_t address;
    ip4_addr_set_u32(&address, network_order);
    xil_printf("%d.%d.%d.%d", ip4_addr1(&address), ip4_addr2(&address),
               ip4_addr3(&address), ip4_addr4(&address));
}

uint32_t net_address(void)
{
    return net_stage == NET_STAGE_READY ? ip4_addr_get_u32(netif_ip4_addr(&interface)) : 0u;
}

void net_report(uint32_t seconds)
{
    if (net_stage != NET_STAGE_DHCP && net_stage != NET_STAGE_READY) return;
    /* Aligned 32-bit reads of values the tcpip thread writes: each is atomic. */
    const uint32_t ip = ip4_addr_get_u32(netif_ip4_addr(&interface));
    if (ip != reported_ip) {
        reported_ip = ip;
        if (ip) {
            net_stage = NET_STAGE_READY;
            xil_printf("NET_READY: ");
            print_ipv4(ip);
            xil_printf(" UDP %u; RX ring @%08x\r\nNETMASK: ", NET_UDP_PORT, NET_RX_BASE);
            print_ipv4(ip4_addr_get_u32(netif_ip4_netmask(&interface)));
            xil_printf(" GATEWAY: ");
            print_ipv4(ip4_addr_get_u32(netif_ip4_gw(&interface)));
            xil_printf("\r\n");
        } else {
            net_stage = NET_STAGE_DHCP;
            xil_printf("net: DHCP lease lost; waiting for a new lease\r\n");
        }
    } else if (!ip && seconds % 30u == 0) {
        xil_printf("net: still waiting for DHCP; check cable, router and DHCP server\r\n");
    }
    if (!ip && (seconds % 30u == 0 || (seconds < 30u && seconds % 5u == 0))) {
        const uint32_t mac = XPAR_AXI_ETHERNETLITE_0_BASEADDR, intc = XPAR_AXI_INTC_0_BASEADDR;
        struct dhcp *client = netif_dhcp_data(&interface);
        xil_printf("NET DIAG: TX=%u TXerr=%u RX=%u DHCPtx=%u DHCPrx=%u IRQ=%u dhcp_state=%d tries=%d\r\n",
                   eth_tx_calls, eth_tx_errors, eth_rx_frames, dhcp_tx, dhcp_rx, mac_irqs,
                   client ? client->state : -1, client ? client->tries : -1);
        xil_printf("MAC DIAG: GIER=%08x TSR=%08x/%08x RSR=%08x/%08x INTC ISR=%08x IER=%08x MER=%08x\r\n",
                   XEmacLite_ReadReg(mac, XEL_GIER_OFFSET),
                   XEmacLite_ReadReg(mac, XEL_TSR_OFFSET),
                   XEmacLite_ReadReg(mac, XEL_TSR_OFFSET + XEL_BUFFER_OFFSET),
                   XEmacLite_ReadReg(mac, XEL_RSR_OFFSET),
                   XEmacLite_ReadReg(mac, XEL_RSR_OFFSET + XEL_BUFFER_OFFSET),
                   XIntc_In32(intc + XIN_ISR_OFFSET), XIntc_In32(intc + XIN_IER_OFFSET),
                   XIntc_In32(intc + XIN_MER_OFFSET));
        uint16_t control = 0, first = 0, current = 0, special = 0, errors = 0;
        /* BMSR twice: the first read returns latched-low link events. */
        XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 0, &control);
        XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 1, &first);
        XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 1, &current);
        XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 31, &special);
        XEmacLite_PhyRead(&mdio, NET_PHY_ADDR, 26, &errors);
        xil_printf("PHY DIAG: BMCR=%04x BMSR=%04x/%04x HCD=%d SYMERR=%d\r\n",
                   control, first, current, (special >> 2) & 7, errors);
    }
}
