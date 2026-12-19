/*
    Part of Hilde, under the Apache License v2.0 with LLVM Exceptions.
    See LICENSE file for details.

    Copyright (c) 2026 Heiko Zimmermann <code@heiko-zimmermann.com>
    SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
*/

/*
 * Ed448 of RFC 8032 and SHAKE256 of FIPS 202, for systems whose libcrypto has
 * no Ed448.  Every value lives on the stack of the call; nothing is
 * allocated, so nothing is owned past a return.  Secret values are wiped
 * before a function returns.  The arithmetic on secrets has no branch and
 * no index that depends on them.
 */

#include "internal.h"

/* SHAKE256: Keccak-f[1600] with a rate of 136 bytes. */
struct hilde_shake {
  uint64_t lanes[25];
  size_t taken;  /* bytes absorbed into the current block */
};

static const uint64_t hilde_keccak_rounds[24] = {
  0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL,
  0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL,
  0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
  0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL,
  0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
  0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL
};

static const unsigned hilde_keccak_rotations[24] = {
  1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44
};

static const unsigned hilde_keccak_lanes[24] = {
  10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1
};

static uint64_t hilde_keccak_rotl(uint64_t x, unsigned n) {
  return (x << n) | (x >> (64 - n));
}

static void hilde_keccak_permute(uint64_t* st) {
  uint64_t bc[5];
  uint64_t t;
  int round;
  int i;
  int j;

  for (round = 0; round < 24; round++) {
    for (i = 0; i < 5; i++) {
      bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20];
    }
    for (i = 0; i < 5; i++) {
      t = bc[(i + 4) % 5] ^ hilde_keccak_rotl(bc[(i + 1) % 5], 1);
      for (j = 0; j < 25; j += 5) {
        st[j + i] ^= t;
      }
    }
    t = st[1];
    for (i = 0; i < 24; i++) {
      unsigned lane = hilde_keccak_lanes[i];

      bc[0] = st[lane];
      st[lane] = hilde_keccak_rotl(t, hilde_keccak_rotations[i]);
      t = bc[0];
    }
    for (j = 0; j < 25; j += 5) {
      for (i = 0; i < 5; i++) {
        bc[i] = st[j + i];
      }
      for (i = 0; i < 5; i++) {
        st[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5];
      }
    }
    st[0] ^= hilde_keccak_rounds[round];
  }
}

#define HILDE_SHAKE_RATE 136

static void hilde_shake_start(struct hilde_shake* s) {
  memset(s, 0, sizeof *s);
}

static void hilde_shake_absorb(struct hilde_shake* s, const uint8_t* in, size_t size) {
  size_t i;

  for (i = 0; i < size; i++) {
    s->lanes[s->taken / 8] ^= ((uint64_t) in[i]) << (8 * (s->taken % 8));
    s->taken++;
    if (s->taken == HILDE_SHAKE_RATE) {
      hilde_keccak_permute(s->lanes);
      s->taken = 0;
    }
  }
}

/* Pads the input and squeezes size bytes; the state is of no use after. */
static void hilde_shake_finish(struct hilde_shake* s, uint8_t* out, size_t size) {
  size_t i;
  size_t at = 0;

  s->lanes[s->taken / 8] ^= ((uint64_t) 0x1f) << (8 * (s->taken % 8));
  s->lanes[(HILDE_SHAKE_RATE - 1) / 8] ^= ((uint64_t) 0x80) << (8 * ((HILDE_SHAKE_RATE - 1) % 8));
  hilde_keccak_permute(s->lanes);
  for (i = 0; i < size; i++) {
    if (at == HILDE_SHAKE_RATE) {
      hilde_keccak_permute(s->lanes);
      at = 0;
    }
    out[i] = (uint8_t) (s->lanes[at / 8] >> (8 * (at % 8)));
    at++;
  }
  hilde_wipe(s, sizeof *s);
}

void hilde_shake256(uint8_t* out, size_t out_size, const uint8_t* in, size_t in_size) {
  struct hilde_shake s;

  hilde_shake_start(&s);
  hilde_shake_absorb(&s, in, in_size);
  hilde_shake_finish(&s, out, out_size);
}

/* 1 when the size bytes at a and b are the same, in a time that does not
   depend on where they differ. */
static int hilde_ed448_equal(const uint8_t* a, const uint8_t* b, size_t size) {
  uint8_t acc = 0;
  size_t i;

  for (i = 0; i < size; i++) {
    acc |= (uint8_t) (a[i] ^ b[i]);
  }
  return acc == 0;
}

/* The field of p = 2^448 - 2^224 - 1, in 32 limbs of 14 bits.  2^448 is
   2^224 + 1 modulo p, so a carry out of the top limb goes into limbs 0
   and 16.  After hilde_fe_carry every limb is below 2^15. */
#define HILDE_FE_LIMBS 32
#define HILDE_FE_BITS 14
#define HILDE_FE_MASK 0x3fffULL

typedef uint64_t hilde_fe[HILDE_FE_LIMBS];

static void hilde_fe_carry_pass(uint64_t* o) {
  int i;
  uint64_t c;

  for (i = 0; i < HILDE_FE_LIMBS - 1; i++) {
    c = o[i] >> HILDE_FE_BITS;
    o[i] &= HILDE_FE_MASK;
    o[i + 1] += c;
  }
  c = o[HILDE_FE_LIMBS - 1] >> HILDE_FE_BITS;
  o[HILDE_FE_LIMBS - 1] &= HILDE_FE_MASK;
  o[0] += c;
  o[16] += c;
}

static void hilde_fe_carry(uint64_t* o) {
  hilde_fe_carry_pass(o);
  hilde_fe_carry_pass(o);
}

static void hilde_fe_set(uint64_t* o, uint64_t small) {
  memset(o, 0, sizeof(hilde_fe));
  o[0] = small;
  hilde_fe_carry(o);
}

static void hilde_fe_copy(uint64_t* o, const uint64_t* a) {
  memcpy(o, a, sizeof(hilde_fe));
}

static void hilde_fe_add(uint64_t* o, const uint64_t* a, const uint64_t* b) {
  int i;

  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    o[i] = a[i] + b[i];
  }
  hilde_fe_carry(o);
}

/* a - b + 4p, limb by limb: every limb of 4p is at least 0xfff8, above
   every limb of a carried b, so no limb goes below zero. */
static void hilde_fe_sub(uint64_t* o, const uint64_t* a, const uint64_t* b) {
  int i;

  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    o[i] = a[i] + ((i == 16) ? 0xfff8ULL : 0xfffcULL) - b[i];
  }
  hilde_fe_carry(o);
}

static void hilde_fe_mul(uint64_t* o, const uint64_t* a, const uint64_t* b) {
  uint64_t t[2 * HILDE_FE_LIMBS - 1];
  int i;
  int j;

  memset(t, 0, sizeof t);
  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    for (j = 0; j < HILDE_FE_LIMBS; j++) {
      t[i + j] += a[i] * b[j];
    }
  }
  for (i = 2 * HILDE_FE_LIMBS - 2; i >= HILDE_FE_LIMBS; i--) {
    t[i - HILDE_FE_LIMBS] += t[i];
    t[i - HILDE_FE_LIMBS / 2] += t[i];
  }
  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    o[i] = t[i];
  }
  hilde_fe_carry(o);
  hilde_fe_carry(o);
}

static void hilde_fe_square(uint64_t* o, const uint64_t* a) {
  hilde_fe_mul(o, a, a);
}

/* o = a when flag is 1, unchanged when it is 0, without a branch. */
static void hilde_fe_select(uint64_t* o, const uint64_t* a, uint64_t flag) {
  uint64_t mask = (uint64_t) 0 - flag;
  int i;

  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    o[i] ^= mask & (o[i] ^ a[i]);
  }
}

/* The 56 bytes of the canonical value, least significant first. */
static void hilde_fe_bytes(uint8_t* out, const uint64_t* a) {
  uint64_t t[HILDE_FE_LIMBS];
  uint64_t m[HILDE_FE_LIMBS];
  uint64_t borrow = 0;
  uint64_t acc = 0;
  int bits = 0;
  int at = 0;
  int i;

  hilde_fe_copy(t, a);
  hilde_fe_carry(t);
  hilde_fe_carry(t);
  /* t is below 2^448 now, so less than 2p: subtract p once if it fits. */
  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    uint64_t limb = (i == 16) ? 0x3ffeULL : 0x3fffULL;
    uint64_t d = t[i] - limb - borrow;

    borrow = d >> 63;
    m[i] = d & HILDE_FE_MASK;
  }
  hilde_fe_select(t, m, 1 - borrow);
  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    acc |= t[i] << bits;
    bits += HILDE_FE_BITS;
    while (bits >= 8) {
      out[at++] = (uint8_t) acc;
      acc >>= 8;
      bits -= 8;
    }
  }
  hilde_wipe(t, sizeof t);
  hilde_wipe(m, sizeof m);
}

/* From 56 bytes; 0 when they are not the canonical form of a value. */
static int hilde_fe_from_bytes(uint64_t* o, const uint8_t* in) {
  uint8_t back[56];
  uint64_t acc = 0;
  int bits = 0;
  int at = 0;
  int i;

  for (i = 0; i < HILDE_FE_LIMBS; i++) {
    while (bits < HILDE_FE_BITS) {
      acc |= ((uint64_t) in[at++]) << bits;
      bits += 8;
    }
    o[i] = acc & HILDE_FE_MASK;
    acc >>= HILDE_FE_BITS;
    bits -= HILDE_FE_BITS;
  }
  hilde_fe_bytes(back, o);
  return hilde_ed448_equal(back, in, sizeof back);
}

static int hilde_fe_is_zero(const uint64_t* a) {
  uint8_t b[56];
  uint8_t acc = 0;
  int i;

  hilde_fe_bytes(b, a);
  for (i = 0; i < 56; i++) {
    acc |= b[i];
  }
  return acc == 0;
}

static int hilde_fe_is_odd(const uint64_t* a) {
  uint8_t b[56];

  hilde_fe_bytes(b, a);
  return b[0] & 1;
}

/* a to the power of 2^448 - 2^224 - 3 (an inverse) or 2^446 - 2^222 - 1
   (a step of the square root): every bit set but those named. */
static void hilde_fe_pow(uint64_t* o, const uint64_t* a, int top, int clear1, int clear2) {
  hilde_fe r;
  int i;

  hilde_fe_set(r, 1);
  for (i = top; i >= 0; i--) {
    hilde_fe_square(r, r);
    if (i != clear1 && i != clear2) {
      hilde_fe_mul(r, r, a);
    }
  }
  hilde_fe_copy(o, r);
}

static void hilde_fe_invert(uint64_t* o, const uint64_t* a) {
  hilde_fe_pow(o, a, 447, 224, 1);
}

static void hilde_fe_from_decimal(uint64_t* o, const char* digits) {
  hilde_fe ten;
  hilde_fe digit;

  hilde_fe_set(o, 0);
  hilde_fe_set(ten, 10);
  for (; *digits != '\0'; digits++) {
    hilde_fe_mul(o, o, ten);
    hilde_fe_set(digit, (uint64_t) (*digits - '0'));
    hilde_fe_add(o, o, digit);
  }
}

/* Points of the curve x^2 + y^2 = 1 + d x^2 y^2 with d = -39081, in
   projective coordinates (X : Y : Z).  The addition of RFC 8032 is
   complete, so it doubles as well. */
struct hilde_point {
  hilde_fe x;
  hilde_fe y;
  hilde_fe z;
};

static void hilde_curve_d(uint64_t* d) {
  hilde_fe zero;
  hilde_fe n;

  hilde_fe_set(zero, 0);
  hilde_fe_set(n, 39081);
  hilde_fe_sub(d, zero, n);
}

static void hilde_point_add(struct hilde_point* o, const struct hilde_point* p, const struct hilde_point* q,
                            const uint64_t* d) {
  hilde_fe a, b, c, dd, e, f, g, h, t, u;

  hilde_fe_mul(a, p->z, q->z);
  hilde_fe_square(b, a);
  hilde_fe_mul(c, p->x, q->x);
  hilde_fe_mul(dd, p->y, q->y);
  hilde_fe_mul(e, c, dd);
  hilde_fe_mul(e, e, d);
  hilde_fe_sub(f, b, e);
  hilde_fe_add(g, b, e);
  hilde_fe_add(t, p->x, p->y);
  hilde_fe_add(u, q->x, q->y);
  hilde_fe_mul(h, t, u);
  hilde_fe_sub(h, h, c);
  hilde_fe_sub(h, h, dd);
  hilde_fe_mul(t, a, f);
  hilde_fe_mul(o->x, t, h);
  hilde_fe_sub(u, dd, c);
  hilde_fe_mul(t, a, g);
  hilde_fe_mul(o->y, t, u);
  hilde_fe_mul(o->z, f, g);
}

/* o = 2 p, the doubling of RFC 8032. */
static void hilde_point_double(struct hilde_point* o, const struct hilde_point* p) {
  hilde_fe b, c, dd, e, h, j, t;

  hilde_fe_add(t, p->x, p->y);
  hilde_fe_square(b, t);
  hilde_fe_square(c, p->x);
  hilde_fe_square(dd, p->y);
  hilde_fe_add(e, c, dd);
  hilde_fe_square(h, p->z);
  hilde_fe_add(h, h, h);
  hilde_fe_sub(j, e, h);
  hilde_fe_sub(t, b, e);
  hilde_fe_mul(o->x, t, j);
  hilde_fe_sub(t, c, dd);
  hilde_fe_mul(o->y, e, t);
  hilde_fe_mul(o->z, e, j);
}

static void hilde_point_identity(struct hilde_point* o) {
  hilde_fe_set(o->x, 0);
  hilde_fe_set(o->y, 1);
  hilde_fe_set(o->z, 1);
}

static void hilde_point_select(struct hilde_point* o, const struct hilde_point* a, uint64_t flag) {
  hilde_fe_select(o->x, a->x, flag);
  hilde_fe_select(o->y, a->y, flag);
  hilde_fe_select(o->z, a->z, flag);
}

/* o = k p for k of 57 bytes, least significant first, the same steps for
   every k. */
static void hilde_point_mul(struct hilde_point* o, const uint8_t* k, const struct hilde_point* p, const uint64_t* d) {
  struct hilde_point q;
  struct hilde_point t;
  int i;

  hilde_point_identity(&q);
  for (i = 57 * 8 - 1; i >= 0; i--) {
    hilde_point_double(&q, &q);
    hilde_point_add(&t, &q, p, d);
    hilde_point_select(&q, &t, (uint64_t) ((k[i / 8] >> (i % 8)) & 1));
  }
  *o = q;
  hilde_wipe(&q, sizeof q);
  hilde_wipe(&t, sizeof t);
}

static void hilde_point_base(struct hilde_point* o) {
  hilde_fe_from_decimal(o->x,
    "224580040295924300187604334099896036246789641632564134246125461686950415467406032909029192869357953"
    "282578032075146446173674602635247710");
  hilde_fe_from_decimal(o->y,
    "298819210078481492676017930443930673437544040154080242095928241372331506189835876003536878655418784"
    "733982303233503462500531545062832660");
  hilde_fe_set(o->z, 1);
}

static void hilde_point_encode(uint8_t* out, const struct hilde_point* p) {
  hilde_fe zi;
  hilde_fe x;
  hilde_fe y;

  hilde_fe_invert(zi, p->z);
  hilde_fe_mul(x, p->x, zi);
  hilde_fe_mul(y, p->y, zi);
  hilde_fe_bytes(out, y);
  out[56] = (uint8_t) (hilde_fe_is_odd(x) << 7);
}

/* The point of 57 bytes; 0 when they encode none.  Public values only. */
static int hilde_point_decode(struct hilde_point* o, const uint8_t* in, const uint64_t* d) {
  hilde_fe one, u, v, w, x, t;
  int sign = in[56] >> 7;

  if ((in[56] & 0x7f) != 0 || !hilde_fe_from_bytes(o->y, in)) {
    return 0;
  }
  hilde_fe_set(one, 1);
  hilde_fe_square(t, o->y);
  hilde_fe_sub(u, t, one);
  hilde_fe_mul(v, t, d);
  hilde_fe_sub(v, v, one);
  /* x = u^3 v (u^5 v^3)^((p - 3) / 4) */
  hilde_fe_square(t, u);
  hilde_fe_mul(w, t, u);
  hilde_fe_mul(x, w, v);
  hilde_fe_mul(w, w, t);
  hilde_fe_square(t, v);
  hilde_fe_mul(t, t, v);
  hilde_fe_mul(w, w, t);
  hilde_fe_pow(w, w, 445, 222, -1);
  hilde_fe_mul(x, x, w);
  hilde_fe_square(t, x);
  hilde_fe_mul(t, t, v);
  hilde_fe_sub(t, t, u);
  if (!hilde_fe_is_zero(t)) {
    return 0;
  }
  if (hilde_fe_is_zero(x) && sign) {
    return 0;
  }
  if (hilde_fe_is_odd(x) != sign) {
    hilde_fe zero;

    hilde_fe_set(zero, 0);
    hilde_fe_sub(x, zero, x);
  }
  hilde_fe_copy(o->x, x);
  hilde_fe_set(o->z, 1);
  return 1;
}

/* Scalars modulo the order L = 2^446 - 138180668098951153520073867485154268
   80336692474882178609894547503885, in 57 bytes, least significant first. */
#define HILDE_SC_BYTES 57

static void hilde_sc_order(uint8_t* l) {
  static const char c[] = "13818066809895115352007386748515426880336692474882178609894547503885";
  uint8_t n[HILDE_SC_BYTES];
  unsigned borrow = 0;
  const char* digit;
  int i;

  memset(n, 0, sizeof n);
  for (digit = c; *digit != '\0'; digit++) {
    unsigned carry = (unsigned) (*digit - '0');

    for (i = 0; i < HILDE_SC_BYTES; i++) {
      unsigned v = n[i] * 10u + carry;

      n[i] = (uint8_t) v;
      carry = v >> 8;
    }
  }
  memset(l, 0, HILDE_SC_BYTES);
  l[55] = 0x40;
  for (i = 0; i < HILDE_SC_BYTES; i++) {
    unsigned v = (unsigned) l[i] - n[i] - borrow;

    l[i] = (uint8_t) v;
    borrow = (v >> 8) & 1;
  }
}

/* in of size bytes modulo L, bit by bit from the top, with a subtraction
   made or not by a mask. */
static void hilde_sc_reduce(uint8_t* out, const uint8_t* in, size_t size) {
  uint8_t l[HILDE_SC_BYTES];
  uint8_t r[HILDE_SC_BYTES];
  uint8_t m[HILDE_SC_BYTES];
  size_t bit;
  int i;

  hilde_sc_order(l);
  memset(r, 0, sizeof r);
  for (bit = size * 8; bit-- > 0;) {
    unsigned carry = (in[bit / 8] >> (bit % 8)) & 1;
    unsigned borrow = 0;
    uint8_t mask;

    for (i = 0; i < HILDE_SC_BYTES; i++) {
      unsigned v = ((unsigned) r[i] << 1) | carry;

      r[i] = (uint8_t) v;
      carry = v >> 8;
    }
    for (i = 0; i < HILDE_SC_BYTES; i++) {
      unsigned v = (unsigned) r[i] - l[i] - borrow;

      m[i] = (uint8_t) v;
      borrow = (v >> 8) & 1;
    }
    mask = (uint8_t) (0u - (1u - borrow));
    for (i = 0; i < HILDE_SC_BYTES; i++) {
      r[i] ^= mask & (r[i] ^ m[i]);
    }
  }
  memcpy(out, r, HILDE_SC_BYTES);
  hilde_wipe(r, sizeof r);
  hilde_wipe(m, sizeof m);
}

/* out = (a + b c) mod L. */
static void hilde_sc_muladd(uint8_t* out, const uint8_t* a, const uint8_t* b, const uint8_t* c) {
  uint32_t t[2 * HILDE_SC_BYTES + 1];
  uint8_t wide[2 * HILDE_SC_BYTES + 1];
  uint32_t carry = 0;
  int i;
  int j;

  memset(t, 0, sizeof t);
  for (i = 0; i < HILDE_SC_BYTES; i++) {
    t[i] += a[i];
    for (j = 0; j < HILDE_SC_BYTES; j++) {
      t[i + j] += (uint32_t) b[i] * c[j];
    }
  }
  for (i = 0; i < 2 * HILDE_SC_BYTES + 1; i++) {
    uint32_t v = t[i] + carry;

    wide[i] = (uint8_t) v;
    carry = v >> 8;
  }
  hilde_sc_reduce(out, wide, sizeof wide);
  hilde_wipe(t, sizeof t);
  hilde_wipe(wide, sizeof wide);
}

/* 1 when s, of 57 bytes, is below L. */
static int hilde_sc_canonical(const uint8_t* s) {
  uint8_t l[HILDE_SC_BYTES];
  int i;

  hilde_sc_order(l);
  for (i = HILDE_SC_BYTES - 1; i >= 0; i--) {
    if (s[i] != l[i]) {
      return s[i] < l[i];
    }
  }
  return 0;
}

static void hilde_ed448_dom(struct hilde_shake* s, const uint8_t* context, size_t context_size) {
  static const uint8_t name[8] = { 'S', 'i', 'g', 'E', 'd', '4', '4', '8' };
  uint8_t head[2];

  head[0] = 0;
  head[1] = (uint8_t) context_size;
  hilde_shake_absorb(s, name, sizeof name);
  hilde_shake_absorb(s, head, sizeof head);
  hilde_shake_absorb(s, context, context_size);
}

/* The secret scalar and the prefix of a seed of 57 bytes. */
static void hilde_ed448_expand(uint8_t* scalar, uint8_t* prefix, const uint8_t* seed) {
  uint8_t h[114];

  hilde_shake256(h, sizeof h, seed, 57);
  memcpy(scalar, h, 57);
  scalar[0] &= 0xfc;
  scalar[55] |= 0x80;
  scalar[56] = 0;
  memcpy(prefix, h + 57, 57);
  hilde_wipe(h, sizeof h);
}

void hilde_ed448_public(uint8_t* public_key, const uint8_t* seed) {
  uint8_t scalar[57];
  uint8_t prefix[57];
  struct hilde_point b;
  struct hilde_point a;
  hilde_fe d;

  hilde_curve_d(d);
  hilde_ed448_expand(scalar, prefix, seed);
  hilde_point_base(&b);
  hilde_point_mul(&a, scalar, &b, d);
  hilde_point_encode(public_key, &a);
  hilde_wipe(scalar, sizeof scalar);
  hilde_wipe(prefix, sizeof prefix);
  hilde_wipe(&a, sizeof a);
}

/* The signature of 114 bytes of message with context, at most 255 bytes,
   under the seed of 57 bytes. */
void hilde_ed448_sign(uint8_t* signature, const uint8_t* seed, const uint8_t* context, size_t context_size,
                      const uint8_t* message, size_t message_size) {
  uint8_t scalar[57];
  uint8_t prefix[57];
  uint8_t public_key[57];
  uint8_t h[114];
  uint8_t r[57];
  uint8_t k[57];
  struct hilde_shake s;
  struct hilde_point b;
  struct hilde_point p;
  hilde_fe d;

  hilde_curve_d(d);
  hilde_ed448_expand(scalar, prefix, seed);
  hilde_point_base(&b);
  hilde_point_mul(&p, scalar, &b, d);
  hilde_point_encode(public_key, &p);
  hilde_shake_start(&s);
  hilde_ed448_dom(&s, context, context_size);
  hilde_shake_absorb(&s, prefix, sizeof prefix);
  hilde_shake_absorb(&s, message, message_size);
  hilde_shake_finish(&s, h, sizeof h);
  hilde_sc_reduce(r, h, sizeof h);
  hilde_point_mul(&p, r, &b, d);
  hilde_point_encode(signature, &p);
  hilde_shake_start(&s);
  hilde_ed448_dom(&s, context, context_size);
  hilde_shake_absorb(&s, signature, 57);
  hilde_shake_absorb(&s, public_key, sizeof public_key);
  hilde_shake_absorb(&s, message, message_size);
  hilde_shake_finish(&s, h, sizeof h);
  hilde_sc_reduce(k, h, sizeof h);
  hilde_sc_muladd(signature + 57, r, k, scalar);
  hilde_wipe(scalar, sizeof scalar);
  hilde_wipe(prefix, sizeof prefix);
  hilde_wipe(r, sizeof r);
  hilde_wipe(h, sizeof h);
  hilde_wipe(&p, sizeof p);
}

/* 1 when signature holds for message with context under public_key. */
hilde_int32_t hilde_ed448_verify(const uint8_t* signature, const uint8_t* public_key, const uint8_t* context,
                                 size_t context_size, const uint8_t* message, size_t message_size) {
  uint8_t h[114];
  uint8_t k[57];
  uint8_t left[57];
  uint8_t right[57];
  struct hilde_shake s;
  struct hilde_point a;
  struct hilde_point r;
  struct hilde_point b;
  struct hilde_point sb;
  struct hilde_point ka;
  hilde_fe d;

  hilde_curve_d(d);
  if (!hilde_sc_canonical(signature + 57) || !hilde_point_decode(&a, public_key, d)
      || !hilde_point_decode(&r, signature, d)) {
    return 0;
  }
  hilde_shake_start(&s);
  hilde_ed448_dom(&s, context, context_size);
  hilde_shake_absorb(&s, signature, 57);
  hilde_shake_absorb(&s, public_key, 57);
  hilde_shake_absorb(&s, message, message_size);
  hilde_shake_finish(&s, h, sizeof h);
  hilde_sc_reduce(k, h, sizeof h);
  hilde_point_base(&b);
  hilde_point_mul(&sb, signature + 57, &b, d);
  hilde_point_mul(&ka, k, &a, d);
  hilde_point_add(&ka, &ka, &r, d);
  hilde_point_double(&sb, &sb);
  hilde_point_double(&sb, &sb);
  hilde_point_double(&ka, &ka);
  hilde_point_double(&ka, &ka);
  hilde_point_encode(left, &sb);
  hilde_point_encode(right, &ka);
  return hilde_ed448_equal(left, right, sizeof left) ? 1 : 0;
}
