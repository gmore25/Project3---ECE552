# p8bench.asm -- local stand-in for the hidden Project 8 benchmark.
# Four parts, matching the spec's description:
#   A) streaming pass over an 8 KB array (8x the 1 KB cache)
#   B) repeated accesses to 4 addresses that map to the SAME cache set
#   C) data-dependent branches: insertion sort + binary search on random data
#   D) 8x8 matrix multiply (multiply done with shift-and-add, since RV32I
#      has no mul instruction)
# Ends with a0 = 1 (pass) or a0 = 0xdead (fail), then ebreak.
# Needs the 64 KB data memory in tb_p8.v (data lives at 0x1000-0x7300).

  .text
  .align 2
  .globl _start
_start:
  li s11, 0                 # running checksum

# ---------------- Part A: streaming ----------------
  li s0, 0x1000             # array base
  li s1, 2048               # 2048 words = 8 KB
  mv t0, s0
  li t1, 0
a_fill:
  sw t1, 0(t0)
  addi t1, t1, 3
  addi t0, t0, 4
  addi s1, s1, -1
  bnez s1, a_fill

  li s1, 2048
  mv t0, s0
  li t2, 0
a_sum:
  lw t3, 0(t0)
  add t2, t2, t3
  addi t0, t0, 4
  addi s1, s1, -1
  bnez s1, a_sum
  li t4, 0x5FF400           # expected sum of 3*i, i < 2048
  bne t2, t4, fail
  add s11, s11, t2

# ---------------- Part B: conflicting addresses ----------------
# Stride 512 B => same set in a 32-set, 16-byte-line cache. Four lines
# fight over a 2-way set.
  li s0, 0x4000
  sw zero, 0(s0)
  sw zero, 512(s0)
  sw zero, 1024(s0)
  sw zero, 1536(s0)
  li s1, 256
b_loop:
  lw t1, 0(s0)
  addi t1, t1, 1
  sw t1, 0(s0)
  lw t1, 512(s0)
  addi t1, t1, 1
  sw t1, 512(s0)
  lw t1, 1024(s0)
  addi t1, t1, 1
  sw t1, 1024(s0)
  lw t1, 1536(s0)
  addi t1, t1, 1
  sw t1, 1536(s0)
  addi s1, s1, -1
  bnez s1, b_loop
  lw t1, 1536(s0)
  li t4, 256
  bne t1, t4, fail
  add s11, s11, t1

# ---------------- Part C: sort + search on random data ----------------
  li s0, 0x6000             # array base, 128 words
  li s1, 128
  li t0, 0x12345678         # xorshift32 seed
  mv t1, s0
c_fill:
  slli t2, t0, 13
  xor t0, t0, t2
  srli t2, t0, 17
  xor t0, t0, t2
  slli t2, t0, 5
  xor t0, t0, t2
  sw t0, 0(t1)
  addi t1, t1, 4
  addi s1, s1, -1
  bnez s1, c_fill

  # insertion sort (unsigned)
  li a1, 1                  # i
  li a2, 128                # n
c_outer:
  slli t0, a1, 2
  add t0, t0, s0            # &a[i]
  lw t1, 0(t0)              # key
  addi t2, t0, -4           # &a[j], j = i-1
c_inner:
  bltu t2, s0, c_place      # j < 0
  lw t3, 0(t2)
  bgeu t1, t3, c_place      # a[j] <= key
  sw t3, 4(t2)
  addi t2, t2, -4
  j c_inner
c_place:
  sw t1, 4(t2)
  addi a1, a1, 1
  bne a1, a2, c_outer

  # verify sorted
  mv t0, s0
  li s1, 127
c_chk:
  lw t1, 0(t0)
  lw t2, 4(t0)
  bltu t2, t1, fail
  addi t0, t0, 4
  addi s1, s1, -1
  bnez s1, c_chk

  # binary-search every element; all 128 must be found
  li a3, 0                  # k
  li a4, 0                  # found count
c_search:
  slli t0, a3, 2
  add t0, t0, s0
  lw a5, 0(t0)              # key = a[k]
  li t1, 0                  # lo
  li t2, 127                # hi
c_bs:
  blt t2, t1, c_bs_done
  add t3, t1, t2
  srli t3, t3, 1            # mid
  slli t4, t3, 2
  add t4, t4, s0
  lw t5, 0(t4)
  beq t5, a5, c_found
  bltu t5, a5, c_right
  addi t2, t3, -1
  j c_bs
c_right:
  addi t1, t3, 1
  j c_bs
c_found:
  addi a4, a4, 1
c_bs_done:
  addi a3, a3, 1
  li t0, 128
  bne a3, t0, c_search
  bne a4, t0, fail
  add s11, s11, a4

# ---------------- Part D: 8x8 matrix multiply ----------------
  li s2, 0x7000             # A
  li s3, 0x7100             # B
  li s4, 0x7200             # C
  li s5, 8                  # N
  li a1, 0                  # i
d_fi:
  li a2, 0                  # j
d_fj:
  slli t0, a1, 3
  add t0, t0, a2
  slli t0, t0, 2            # (i*8 + j) * 4
  add t1, a1, a2            # A[i][j] = i + j
  add t2, s2, t0
  sw t1, 0(t2)
  xor t1, a1, a2            # B[i][j] = i ^ j
  add t2, s3, t0
  sw t1, 0(t2)
  addi a2, a2, 1
  bne a2, s5, d_fj
  addi a1, a1, 1
  bne a1, s5, d_fi

  li a1, 0                  # i
d_i:
  li a2, 0                  # j
d_j:
  li a5, 0                  # acc
  li a3, 0                  # k
d_k:
  slli t0, a1, 3
  add t0, t0, a3
  slli t0, t0, 2
  add t0, t0, s2
  lw a6, 0(t0)              # A[i][k]
  slli t0, a3, 3
  add t0, t0, a2
  slli t0, t0, 2
  add t0, t0, s3
  lw a7, 0(t0)              # B[k][j]
d_mul:                      # acc += a6 * a7 (shift-and-add)
  beqz a7, d_mul_done
  andi t1, a7, 1
  beqz t1, d_mul_skip
  add a5, a5, a6
d_mul_skip:
  slli a6, a6, 1
  srli a7, a7, 1
  j d_mul
d_mul_done:
  addi a3, a3, 1
  bne a3, s5, d_k
  slli t0, a1, 3
  add t0, t0, a2
  slli t0, t0, 2
  add t0, t0, s4
  sw a5, 0(t0)              # C[i][j]
  add s11, s11, a5
  addi a2, a2, 1
  bne a2, s5, d_j
  addi a1, a1, 1
  bne a1, s5, d_i

# ---------------- final check ----------------
  li t0, 0x602680           # expected checksum
  bne s11, t0, fail
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak
