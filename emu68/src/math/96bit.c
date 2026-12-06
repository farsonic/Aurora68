#include <stdint.h>

#define unlikely(x)    __builtin_expect(!!(x), 0)

#ifdef EMU68_HOSTED
/* a process (docs/native/01-plan.md): base is a 68k address, the 68k's memory is at emu68_guest_base and big-endian */
extern uintptr_t emu68_guest_base;
#define M_PTR(a)        (emu68_guest_base + (uint32_t)(a))
#if __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
#define RD16(a)         __builtin_bswap16(*(uint16_t *)M_PTR(a))
#define RD64(a)         __builtin_bswap64(*(uint64_t *)M_PTR(a))
#define WR32(a, v)      (*(uint32_t *)M_PTR(a) = __builtin_bswap32(v))
#define WR64(a, v)      (*(uint64_t *)M_PTR(a) = __builtin_bswap64(v))
#else
#define RD16(a)         (*(uint16_t *)M_PTR(a))
#define RD64(a)         (*(uint64_t *)M_PTR(a))
#define WR32(a, v)      (*(uint32_t *)M_PTR(a) = (v))
#define WR64(a, v)      (*(uint64_t *)M_PTR(a) = (v))
#endif
#else
#define RD16(a)         (*(uint16_t *)(a))
#define RD64(a)         (*(uint64_t *)(a))
#define WR32(a, v)      (*(uint32_t *)(a) = (v))
#define WR64(a, v)      (*(uint64_t *)(a) = (v))
#endif

uint64_t Load96bit(uintptr_t __ignore, uintptr_t base)
{
    (void)__ignore;
    
    uint16_t exp = RD16(base);
    uint64_t mant = RD64(base + 4);
    uint64_t ret;

    /* Load zero, positive or negative */
    if (unlikely((exp & 0x7fff) == 0 && mant == 0)) {
        return (uint64_t)exp << 48;
    }

    /* Load infinities */
    if (unlikely((exp & 0x7fff) == 0x7fff && (mant & 0x7fffffffffffffffULL) == 0)) {
        return ((uint64_t)exp << 48) & 0xfff0000000000000ULL;
    }

    /* Load NaN */
    if (unlikely((exp & 0x7fff) == 0x7fff && mant != 0)) {
        return ((uint64_t)exp << 48) | 0xffffffffffffULL;
    }

    /* Extract sign of the number */
    if (exp & 0x8000)
        ret = 0x8000000000000000ULL;
    else
        ret = 0;

    // Rescale exponent
    exp = ((exp & 0x7fff) - 0x3fff + 0x3ff) & 0x7ff;
    ret |= (uint64_t)exp << 52;   

    /* Insert mantissa */
    ret |= (mant >> 11) & 0xfffffffffffffULL;

    return ret;
}

void Store96bit(uint64_t value, uintptr_t base)
{
    uint32_t exp = (value & 0x8000000000000000ULL) >> 32;
    uint64_t mant = 0x8000000000000000ULL;

    /* Store zero, positive or negative */
    if (unlikely((value & 0x7fffffffffffffffULL) == 0))
    {
        WR64(base, value);
        WR32(base + 8, 0);
        return;
    }

    /* Store plus/minus infinity */
    if (unlikely((value & 0x7fffffffffffffffULL) == 0x7ff0000000000000ULL))
    {
        WR64(base, value | 0x000f000000000000ULL);
        WR32(base + 8, 0);
        return;
    }

    /* Store NaN */
    if (unlikely((value & 0x7ff0000000000000ULL) == 0x7ff0000000000000ULL && (value & 0x000fffffffffffff) != 0))
    {
        WR32(base, ((value >> 32) | 0x000f0000ULL) & 0xffff0000);
        WR64(base + 4, 0xffffffffffffffffULL);
        return;
    }

    exp |= (((value >> 52) & 0x7ff) - 0x3ff + 0x3fff) << 16;
    mant |= (value & 0x000fffffffffffffULL) << 11;

    WR32(base, exp);
    WR64(base + 4, mant);
}
