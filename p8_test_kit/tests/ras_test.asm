# ras_test.asm -- shows what a return address stack is for.
# One function (add_one) is called from TWO different call sites, alternating,
# 200 times each. A BTB remembers only the last place a `ret` jumped to, so
# it guesses the wrong return address every time. A return address stack
# remembers where each call came from and guesses right.
# Ends with a0 = 1 (pass) or 0xdead (fail).

  .text
  .align 2
  .globl _start
_start:
  li s0, 200          # iterations
  li s1, 0            # counter incremented by add_one
loop:
  jal ra, add_one     # call site A
  addi s1, s1, 1
  jal ra, add_one     # call site B
  addi s1, s1, 2
  addi s0, s0, -1
  bnez s0, loop

  li t0, 1000         # 200 * (1 + 1 + 1 + 2)
  bne s1, t0, fail
  li a0, 1
  ebreak
fail:
  li a0, 0xdead
  ebreak

add_one:
  addi s1, s1, 1
  ret
