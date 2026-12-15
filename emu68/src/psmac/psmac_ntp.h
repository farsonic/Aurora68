/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_ntp.h - the pieces of network time that need no network: an SNTP request and its answer
 * (RFC 4330), a DNS question for an address and its answer (RFC 1035), and the local time from
 * UTC by a time zone rule (POSIX TZ, or a plain offset). psmac_ip.c sends and receives; the Lisa
 * mode (psmac_lisa.c) sets the Lisa's clock with the result. No state, no kernel calls: the host
 * test (tools/ntp_test.c) runs it as it is.
 *
 * 15 December 2026: the owner asked that the Lisa take its time from the network. The Pi has no
 * clock of its own; until now the Lisa's came from lisa.date= or from what the card remembered.
 */
#ifndef PSMAC_NTP_H
#define PSMAC_NTP_H

#include <stdint.h>

#define NTP_PACKET 48
#define NTP_PORT 123
#define DNS_PORT 53

/* the request: version 4, client mode; the transmit time is the nonce the answer must echo */
uint32_t psmac_ntp_request(uint8_t out[NTP_PACKET], uint32_t nonce_hi, uint32_t nonce_lo);

/* the answer: 1 and the server's receive and transmit times as seconds from 1970 with a fraction in
 * millionths, or 0 when it is not an answer to that request (wrong mode, nonce, stratum 0 or 16, an
 * unsynchronised server, a kiss-o'-death). Times past 2036 (the NTP counter's first wrap) are read as
 * the second era, so it holds until 2104. */
int psmac_ntp_reply(const uint8_t *p, uint32_t n, uint32_t nonce_hi, uint32_t nonce_lo,
                    int64_t *rx_s, uint32_t *rx_us, int64_t *tx_s, uint32_t *tx_us);

/* DNS: a question for NAME's IPv4 address (A, recursion desired), 0 if NAME does not fit */
uint32_t psmac_dns_query(uint8_t *out, uint32_t cap, uint16_t id, const char *name);
/* the first A record of an answer to question id: 1 and the address, 0 otherwise */
int psmac_dns_answer(const uint8_t *p, uint32_t n, uint16_t id, uint8_t ip[4]);

/* time zones */
struct TzRule {
    uint8_t kind;           /* 0 none (no summer time), 1 Mm.w.d, 2 Jn (1-365, no 29 February), 3 n (0-365) */
    uint8_t month, week, wday;
    uint16_t day;
    int32_t at;             /* seconds after local midnight (in the time then in force) */
};
struct TimeZone {
    int32_t std_east;       /* seconds east of Greenwich in standard time */
    int32_t dst_east;       /* ... in summer time */
    int has_dst;
    struct TzRule start, end;
    char std_name[8], dst_name[8];
};
/* "+10", "+10:30", "-5", "0": hours (and minutes) east of Greenwich, no summer time. Anything else
 * is a POSIX TZ string, whose offsets count west: "AEST-10AEDT,M10.1.0,M4.1.0/3", "CET-1CEST,M3.5.0,
 * M10.5.0/3", "EST5EDT" (a summer time without rules takes the United States' since 2007). 1 if it
 * was understood. */
int psmac_tz_parse(const char *s, struct TimeZone *tz);
/* the seconds to add to UTC for local time at utc; *dst says whether summer time was in force */
int32_t psmac_tz_offset(const struct TimeZone *tz, int64_t utc, int *dst);

/* the calendar: days from 1970-01-01 for a date, and back */
int64_t psmac_days_from_civil(int32_t y, unsigned m, unsigned d);
void psmac_civil_from_days(int64_t z, int32_t *y, unsigned *m, unsigned *d);

#endif
