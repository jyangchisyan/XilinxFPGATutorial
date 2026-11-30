#include <stdint.h>
#include <string.h>
#include "xparameters.h"
#include "xil_printf.h"
#include "xintc.h"
#include "xtmrctr_l.h"
#include "xemaclite.h"
#include "mb_interface.h"
#include "lwip/init.h"
#include "lwip/udp.h"
#include "lwip/etharp.h"
#include "lwip/dhcp.h"
#include "netif/xadapter.h"
#include "netif/xemacliteif.h"
#include "net_config.h"

static XIntc intc;
static XEmacLite phy;
static struct netif interface;
static volatile uint32_t tick_ms;
volatile uint32_t network_stage, ddr_failed_addr, udp_rx, udp_tx, udp_dropped;
static uint32_t next_slot;
static netif_input_fn original_input;
static netif_linkoutput_fn original_linkoutput;
volatile uint32_t ethernet_tx_requests, ethernet_rx_packets, ethernet_tx_errors;
volatile uint32_t dhcp_tx_requests, dhcp_rx_packets;

/* Sample both RX done flags before the normal ISR can consume either buffer. */
static volatile uint32_t mac_irqs, rx_done_irqs, rx_callbacks;
static XEmacLite_Handler original_rx_callback;
static void monitor_mac_irq(void *instance)
{
    uint32_t base = XPAR_AXI_ETHERNETLITE_0_BASEADDR;
    uint32_t status = XEmacLite_ReadReg(base, XEL_RSR_OFFSET) |
                      XEmacLite_ReadReg(base, XEL_RSR_OFFSET + XEL_BUFFER_OFFSET);
    ++mac_irqs;
    if (status & XEL_RSR_RECV_DONE_MASK) ++rx_done_irqs;
    XEmacLite_InterruptHandler(instance);
}
static void monitor_rx_callback(void *ref)
{
    ++rx_callbacks;
    original_rx_callback(ref);
}

/* Inspect only Ethernet/IPv4/UDP headers; do not consume or modify the pbuf. */
static void count_dhcp(struct pbuf *packet, int transmit)
{
    uint8_t header[78];
    uint16_t length = pbuf_copy_partial(packet, header, sizeof header, 0);
    if (length < 42 || header[12] != 0x08 || header[13] != 0x00 ||
        (header[14] >> 4) != 4 || header[23] != 17) return;
    unsigned ihl = (header[14] & 15u) * 4u;
    if (ihl < 20 || length < 14 + ihl + 4 ||
        (header[20] & 0x3fu) || header[21]) return;
    unsigned offset = 14 + ihl;
    unsigned source = ((unsigned)header[offset] << 8) | header[offset + 1];
    unsigned destination = ((unsigned)header[offset + 2] << 8) | header[offset + 3];
    if (transmit && source == 68 && destination == 67) ++dhcp_tx_requests;
    if (!transmit && source == 67 && destination == 68) ++dhcp_rx_packets;
}
static err_t diagnostic_input(struct pbuf *packet, struct netif *netif)
{
    ++ethernet_rx_packets;
    count_dhcp(packet, 0);
    return original_input(packet, netif);
}
static err_t diagnostic_output(struct netif *netif, struct pbuf *packet)
{
    ++ethernet_tx_requests;
    count_dhcp(packet, 1);
    err_t result = original_linkoutput(netif, packet);
    if (result != ERR_OK) ++ethernet_tx_errors;
    return result;
}
#if NET_USE_DHCP && !LWIP_DHCP
#error "Enable lwip_dhcp in the BSP before compiling DHCP firmware"
#endif

static void print_ipv4(const ip4_addr_t *address)
{
    xil_printf("%d.%d.%d.%d", ip4_addr1(address), ip4_addr2(address),
               ip4_addr3(address), ip4_addr4(address));
}
static void print_address(void)
{
    xil_printf("READY: ");
    print_ipv4(netif_ip4_addr(&interface));
    xil_printf(" UDP %d; RX ring @%08x\r\n", NET_UDP_PORT, DDR_RX_BASE);
    xil_printf("NETMASK: "); print_ipv4(netif_ip4_netmask(&interface));
    xil_printf(" GATEWAY: "); print_ipv4(netif_ip4_gw(&interface));
    xil_printf("\r\n");
}

u32_t sys_now(void) { return tick_ms; }
static void timer_interrupt(void *unused)
{
    (void)unused;
    uint32_t control = XTmrCtr_GetControlStatusReg(XPAR_AXI_TIMER_0_BASEADDR, 0);
    XTmrCtr_SetControlStatusReg(XPAR_AXI_TIMER_0_BASEADDR, 0, control | XTC_CSR_INT_OCCURED_MASK);
    tick_ms += 50;
}
static void wait_ms(uint32_t ms)
{
    uint32_t start = tick_ms;
    while ((uint32_t)(tick_ms - start) < ms) { __asm__ volatile("nop"); }
}
static int interrupt_init(void)
{
    if (XIntc_Initialize(&intc, XPAR_AXI_INTC_0_DEVICE_ID) != XST_SUCCESS) return 0;
    if (XIntc_Start(&intc, XIN_REAL_MODE) != XST_SUCCESS) return 0;
    microblaze_register_handler((XInterruptHandler)XIntc_InterruptHandler, &intc);
    XIntc_RegisterHandler(XPAR_AXI_INTC_0_BASEADDR, 0, timer_interrupt, 0);
    XTmrCtr_SetLoadReg(XPAR_AXI_TIMER_0_BASEADDR, 0, XPAR_AXI_TIMER_0_CLOCK_FREQ_HZ / 20u - 1u);
    XTmrCtr_SetControlStatusReg(XPAR_AXI_TIMER_0_BASEADDR, 0, XTC_CSR_LOAD_MASK | XTC_CSR_INT_OCCURED_MASK);
    XTmrCtr_SetControlStatusReg(XPAR_AXI_TIMER_0_BASEADDR, 0,
        XTC_CSR_ENABLE_TMR_MASK | XTC_CSR_ENABLE_INT_MASK | XTC_CSR_AUTO_RELOAD_MASK | XTC_CSR_DOWN_COUNT_MASK);
    XIntc_EnableIntr(XPAR_AXI_INTC_0_BASEADDR, 1u); /* Enable timer; defer MAC until queues exist. */
    XIntc_MasterEnable(XPAR_AXI_INTC_0_BASEADDR);
    microblaze_enable_interrupts();
    return 1;
}
static int ddr_test(void)
{
    volatile uint32_t *memory = (volatile uint32_t *)DDR_BASE_ADDR;
    /* Destructive alias test spans the mapped DDR address bits, before RX ring use. */
    memory[0] = 0x6a5a1234u;
    for (uint32_t offset = 4; offset < DDR_TOTAL_BYTES; offset <<= 1)
        memory[offset / 4] = 0xa55a0000u ^ offset;
    if (memory[0] != 0x6a5a1234u) { ddr_failed_addr = DDR_BASE_ADDR; return 0; }
    for (uint32_t offset = 4; offset < DDR_TOTAL_BYTES; offset <<= 1)
        if (memory[offset / 4] != (0xa55a0000u ^ offset)) {
            ddr_failed_addr = DDR_BASE_ADDR + offset; return 0;
        }
    for (unsigned pass = 0; pass < 2; ++pass) {
        for (uint32_t i = 0; i < DDR_TEST_BYTES / 4; ++i)
            memory[i] = (0xa5a50000u ^ i) ^ (pass ? 0xffffffffu : 0u);
        for (uint32_t i = 0; i < DDR_TEST_BYTES / 4; ++i)
            if (memory[i] != ((0xa5a50000u ^ i) ^ (pass ? 0xffffffffu : 0u))) {
                ddr_failed_addr = DDR_BASE_ADDR + 4 * i; return 0;
            }
    }
    return 1;
}
#if NET_PHY_LOOPBACK_TEST
static void phy_loopback_test(void)
{
    /* LAN8720A near-end loopback: 100M full duplex, autonegotiation disabled.
     * No cable echo is required; the PHY's line transmitter is powered down.
     * DDR was tested before this call and is not yet used by the receive ring.
     */
    uint32_t transmit_words[15];
    uint8_t *transmit = (uint8_t *)transmit_words;
    uint8_t *receive = (uint8_t *)DDR_BASE_ADDR;
    unsigned char mac[6] = {0x02, 0, 0, 0, 0, 0x10};
    uint16_t control = 0;
    uint16_t length = 0;
    xil_printf("PHY LOOPBACK: testing MAC/RMII/PHY digital path\r\n");
    XEmacLite_DisableInterrupts(&phy);
    XEmacLite_SetMacAddress(&phy, mac);
    for (unsigned i = 0; i < sizeof transmit_words; ++i) transmit[i] = (uint8_t)(i ^ 0xa5u);
    memcpy(transmit, mac, sizeof mac);
    memcpy(transmit + 6, mac, sizeof mac);
    transmit[12] = 0; transmit[13] = 46; /* IEEE 802.3 length, 60 bytes without FCS. */
    if (XEmacLite_PhyWrite(&phy, NET_PHY_ADDR, 0, 0x6100) != XST_SUCCESS ||
        XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 0, &control) != XST_SUCCESS ||
        (control & 0x7100u) != 0x6100u) {
        xil_printf("PHY LOOPBACK: configuration failed BMCR=%04x\r\n", control);
    } else {
        wait_ms(100);
        for (unsigned broadcast = 0; broadcast < 2; ++broadcast) {
            const char *kind = broadcast ? "broadcast" : "unicast";
            if (broadcast) memset(transmit, 0xff, sizeof mac);
            XEmacLite_FlushReceive(&phy);
            if (XEmacLite_Send(&phy, transmit, sizeof transmit_words) != XST_SUCCESS) {
                xil_printf("PHY LOOPBACK %s: TX submit failed\r\n", kind);
                continue;
            }
            uint32_t start = tick_ms;
            unsigned unrelated = 0;
            do {
                length = XEmacLite_Recv(&phy, receive);
                if (length >= sizeof transmit_words &&
                    !memcmp(transmit, receive, sizeof transmit_words)) break;
                if (length) ++unrelated;
                length = 0;
            } while ((uint32_t)(tick_ms - start) < 1000u);
            xil_printf("PHY LOOPBACK %s: %s submitted=1 received=%d other=%d BMCR=%04x\r\n",
                       kind, length ? "PASS" : "FAIL", length, unrelated, control);
        }
    }
    /* Restore normal negotiation even after failure; DHCP diagnostics can continue. */
    if (XEmacLite_PhyWrite(&phy, NET_PHY_ADDR, 0, 0x1200) != XST_SUCCESS)
        xil_printf("PHY LOOPBACK: restore failed\r\n");
    XEmacLite_FlushReceive(&phy);
}
#endif
static int phy_start(void)
{
    uint16_t id1, id2, status = 0, partner = 0;
    if (XEmacLite_Initialize(&phy, XPAR_AXI_ETHERNETLITE_0_DEVICE_ID) != XST_SUCCESS) return 0;
    wait_ms(100);
    if (XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 2, &id1) != XST_SUCCESS ||
        XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 3, &id2) != XST_SUCCESS) return 0;
    xil_printf("PHY ID=%04x:%04x\r\n", id1, id2);
    if (id1 != 0x0007 || (id2 & 0xfff0) != 0xc0f0) return 0;
#if NET_PHY_LOOPBACK_TEST
    phy_loopback_test();
#else
    xil_printf("PHY LOOPBACK: skipped for RX comparison\r\n");
#endif
    /* Adapter is fixed to 100 Mb/s. Advertise only 100BASE-TX full duplex. */
    if (XEmacLite_PhyWrite(&phy, NET_PHY_ADDR, 4, 0x0101) != XST_SUCCESS ||
        XEmacLite_PhyWrite(&phy, NET_PHY_ADDR, 0, 0x1200) != XST_SUCCESS) return 0;
    for (unsigned i = 0; i < 150; ++i) {
        if (XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 1, &status) != XST_SUCCESS ||
            XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 1, &status) != XST_SUCCESS) return 0;
        if ((status & 0x0024) == 0x0024) {
            if (XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 5, &partner) != XST_SUCCESS) return 0;
            return (partner & 0x0100) != 0;
        }
        wait_ms(100);
    }
    xil_printf("PHY link timeout, BMSR=%04x\r\n", status);
    return 0;
}
/* LAN8720A regs 1 (link latched low), 31 (resolved mode), 26 (symbol errors). */
static void phy_report(void)
{
    uint16_t first, current, special, errors, control;
    if (XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 1, &first) != XST_SUCCESS ||
        XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 1, &current) != XST_SUCCESS ||
        XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 0, &control) != XST_SUCCESS ||
        XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 31, &special) != XST_SUCCESS ||
        XEmacLite_PhyRead(&phy, NET_PHY_ADDR, 26, &errors) != XST_SUCCESS ||
        current == 0xffff || current == 0) {
        xil_printf("MDIO DIAG: invalid PHY status or read failure\r\n");
        return;
    }
    xil_printf("MDIO DIAG: ms=%d BMCR=%04x BMSR=%04x/%04x link=%d/%d AN=%d "
               "HCD=%d SYMERR=%d RXiparp=%d\r\n",
               tick_ms, control, first, current, (first >> 2) & 1, (current >> 2) & 1,
               (current >> 5) & 1, (special >> 2) & 7, errors, ethernet_rx_packets);
    xil_printf("RX DIAG: IRQ=%d doneIRQ=%d callback=%d RXiparp=%d RSR=%08x/%08x IER=%08x\r\n",
               mac_irqs, rx_done_irqs, rx_callbacks, ethernet_rx_packets,
               XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_RSR_OFFSET),
               XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_RSR_OFFSET + XEL_BUFFER_OFFSET),
               XIntc_In32(XPAR_AXI_INTC_0_BASEADDR + XIN_IER_OFFSET));
}
static void receive_udp(void *arg, struct udp_pcb *pcb, struct pbuf *packet,
                        const ip_addr_t *peer, u16_t port)
{
    (void)arg;
    if (!packet) return;
    if (packet->tot_len > UDP_MAX_PAYLOAD) { ++udp_dropped; pbuf_free(packet); return; }
    volatile uint32_t *slot = (volatile uint32_t *)(DDR_RX_BASE + next_slot * DDR_RX_SLOT_BYTES);
    slot[0] = udp_rx;
    slot[1] = packet->tot_len;
    void *payload = (void *)((uintptr_t)slot + 8u);
    if (pbuf_copy_partial(packet, payload, packet->tot_len, 0) != packet->tot_len) {
        ++udp_dropped; pbuf_free(packet); return;
    }
    ++udp_rx;
    next_slot = (next_slot + 1) % DDR_RX_SLOT_COUNT;
    /* Echo is copied back FROM DDR, rather than directly forwarding the incoming pbuf. */
    struct pbuf *reply = pbuf_alloc(PBUF_TRANSPORT, packet->tot_len, PBUF_RAM);
    if (!reply) ++udp_dropped;
    else {
        if (pbuf_take(reply, payload, packet->tot_len) == ERR_OK &&
            udp_sendto(pcb, reply, peer, port) == ERR_OK) ++udp_tx;
        else ++udp_dropped;
        pbuf_free(reply);
    }
    pbuf_free(packet);
}
int main(void)
{
    network_stage = 1;
    xil_printf("\r\nNexys A7: MicroBlaze + DDR2 + RMII/lwIP\r\n");
    if (!ddr_test()) { xil_printf("DDR FAIL @%08x\r\n", ddr_failed_addr); goto failed; }
    xil_printf("DDR PASS: address probes + 1 MiB pattern test\r\n");
    network_stage = 2;
    if (!interrupt_init()) { xil_printf("Interrupt init failed\r\n"); goto failed; }
    for (volatile uint32_t guard = 0; guard < 10000000u && tick_ms == 0; ++guard) {}
    if (tick_ms == 0) { xil_printf("Timer IRQ did not advance; check interrupt vector/controller\r\n"); goto failed; }
    if (!phy_start()) { xil_printf("PHY init/link failed (100M full duplex required)\r\n"); goto failed; }
    xil_printf("PHY LINK: 100 Mb/s full duplex\r\n");
    network_stage = 3;
    lwip_init();
    ip_addr_t ip, mask, gateway;
#if NET_USE_DHCP
    IP4_ADDR(&ip, 0, 0, 0, 0);
    IP4_ADDR(&mask, 0, 0, 0, 0);
#else
    IP4_ADDR(&ip, NET_IP_A, NET_IP_B, NET_IP_C, NET_IP_D);
    IP4_ADDR(&mask, 255, 255, 255, 0);
#endif
    IP4_ADDR(&gateway, 0, 0, 0, 0);
    unsigned char mac[6] = {0x02, 0, 0, 0, 0, 0x10};
    if (!xemac_add(&interface, &ip, &mask, &gateway, mac, XPAR_AXI_ETHERNETLITE_0_BASEADDR)) {
        xil_printf("lwIP netif failed\r\n"); goto failed;
    }
    original_input = interface.input;
    original_linkoutput = interface.linkoutput;
    interface.input = diagnostic_input;
    interface.linkoutput = diagnostic_output;
    struct xemac_s *adapter = interface.state;
    xemacliteif_s *lite = adapter->state;
    XEmacLite *mac_instance = lite->instance;
    original_rx_callback = mac_instance->RecvHandler;
    XEmacLite_SetRecvHandler(mac_instance, mac_instance->RecvRef, monitor_rx_callback);
    XIntc_RegisterHandler(XPAR_AXI_INTC_0_BASEADDR, XPAR_INTC_0_EMACLITE_0_VEC_ID,
                          monitor_mac_irq, mac_instance);
    XIntc_EnableIntr(XPAR_AXI_INTC_0_BASEADDR, 3u); /* concat: timer=0, EthernetLite=1 */
    netif_set_default(&interface);
    netif_set_up(&interface);
    struct udp_pcb *server = udp_new();
    if (!server || udp_bind(server, IP_ADDR_ANY, NET_UDP_PORT) != ERR_OK) {
        xil_printf("UDP bind failed\r\n"); goto failed;
    }
    udp_recv(server, receive_udp, 0);
#if NET_USE_DHCP
    if (dhcp_start(&interface) != ERR_OK) {
        xil_printf("DHCP start failed\r\n"); goto failed;
    }
    xil_printf("DHCP: waiting for a lease; no static fallback\r\n");
    uint32_t fine_last = tick_ms, coarse_last = tick_ms, notice_last = tick_ms;
    uint32_t reported_ip = 0;
#else
    network_stage = 4;
    print_address();
#endif
    phy_report();
    uint32_t mdio_last = tick_ms;
    uint32_t last = tick_ms, arp_last = tick_ms;
    for (;;) {
        xemacif_input(&interface);
        if ((uint32_t)(tick_ms - mdio_last) >= 5000u) {
            mdio_last = tick_ms;
            phy_report();
        }
#if NET_USE_DHCP
        /* RAW_API disables lwIP's central timers: keep retries and leases alive. */
        while ((uint32_t)(tick_ms - fine_last) >= DHCP_FINE_TIMER_MSECS) {
            fine_last += DHCP_FINE_TIMER_MSECS;
            dhcp_fine_tmr();
        }
        while ((uint32_t)(tick_ms - coarse_last) >= DHCP_COARSE_TIMER_MSECS) {
            coarse_last += DHCP_COARSE_TIMER_MSECS;
            dhcp_coarse_tmr();
        }
        uint32_t current_ip = dhcp_supplied_address(&interface) ?
            ip4_addr_get_u32(netif_ip4_addr(&interface)) : 0;
        if (current_ip != reported_ip) {
            reported_ip = current_ip;
            network_stage = current_ip ? 4 : 3;
            if (current_ip) print_address();
            else xil_printf("DHCP: lease lost; waiting for a new lease\r\n");
        }
        if (!current_ip && (uint32_t)(tick_ms - notice_last) >= 30000u) {
            notice_last = tick_ms;
            xil_printf("DHCP: still waiting; check router/DHCP server\r\n");
            struct dhcp *client = netif_dhcp_data(&interface);
            xil_printf("NET DIAG: TXreq=%d TXerr=%d RXiparp=%d DHCPtx=%d DHCPrx=%d state=%d tries=%d\r\n",
                ethernet_tx_requests, ethernet_tx_errors, ethernet_rx_packets,
                dhcp_tx_requests, dhcp_rx_packets, client ? client->state : 0,
                client ? client->tries : 0);
            xil_printf("MAC DIAG: GIER=%08x TSR0=%08x TSR1=%08x RSR0=%08x RSR1=%08x\r\n",
                XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_GIER_OFFSET),
                XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_TSR_OFFSET),
                XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_TSR_OFFSET + XEL_BUFFER_OFFSET),
                XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_RSR_OFFSET),
                XEmacLite_ReadReg(XPAR_AXI_ETHERNETLITE_0_BASEADDR, XEL_RSR_OFFSET + XEL_BUFFER_OFFSET));
        }
#endif
        /* Xilinx RAW_API BSP uses NO_SYS_NO_TIMERS=1; service ARP explicitly. */
        if ((uint32_t)(tick_ms - arp_last) >= ARP_TMR_INTERVAL) {
            arp_last = tick_ms;
            etharp_tmr();
        }
        if ((uint32_t)(tick_ms - last) >= 1000) {
            last = tick_ms;
            if (network_stage == 4) *(volatile uint32_t *)0x40000000u ^= 1;
            else *(volatile uint32_t *)0x40000000u = 0;
        }
    }
failed:
    network_stage |= 0xdead0000u;
    for (;;) { __asm__ volatile("nop"); }
}
