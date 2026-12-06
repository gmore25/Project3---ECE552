#!/usr/bin/env bash
# run_tests.sh -- run every test program on one version of your processor.
#
#   ./run_tests.sh designs/baseline            # run baseline first (reference traces)
#   ./run_tests.sh designs/step2               # then any other version
#
# Needs: iverilog + vvp, Docker (for the course's RISC-V assembler image), xxd.
# For each test it prints the CPI and a status:
#   SAME      retired-instruction trace identical to the baseline's (correct)
#   DIFF      trace differs from baseline -> this version broke something
#   HANG      did not halt before the cycle limit
#   TRAP      an instruction trapped
#   PASS/FAIL p8bench's own self-check (a0 = 1 or 0xdead)
set -u

KIT=$(cd "$(dirname "$0")" && pwd)
DESIGN=$(cd "${1:?usage: ./run_tests.sh <folder with your .v files>}" && pwd)
LABEL=$(basename "$DESIGN")
BASE_RESULTS="$KIT/results/baseline"
WORK="$KIT/results/$LABEL"
MEMDIR="$KIT/results/_programs"
mkdir -p "$WORK" "$MEMDIR"

# 1. Assemble every test once (cached in results/_programs).
for asm in "$KIT"/tests/*.asm; do
    name=$(basename "$asm" .asm)
    [ -f "$MEMDIR/$name.mem" ] && continue
    docker run --rm -v "$KIT/tests":/src coderkalyan/ece552-tools:latest bash -c "
        cd /tmp &&
        riscv64-unknown-elf-as -march=rv32i -mabi=ilp32 /src/$name.asm -o $name.o &&
        riscv64-unknown-elf-objcopy -O binary -j .text --pad-to=0x400 $name.o $name.hex &&
        cat $name.hex" > "$MEMDIR/$name.hex" || { echo "assemble failed: $name"; continue; }
    xxd -g 1 -c 4 -p "$MEMDIR/$name.hex" | sed 's/../& /g' > "$MEMDIR/$name.mem"
done

# 2. Compile the design with both testbenches.
iverilog -g2012 -o "$WORK/sim.out"  "$KIT/tb.v"    "$KIT/tb_memory.v" "$DESIGN"/*.v || exit 1
iverilog -g2012 -o "$WORK/sim8.out" "$KIT/tb_p8.v" "$KIT/tb_memory.v" "$DESIGN"/*.v || exit 1

# 3. Run each test.
printf "%-22s %-10s %s\n" "TEST ($LABEL)" "CPI" "STATUS"
for mem in "$MEMDIR"/*.mem; do
    name=$(basename "$mem" .mem)
    sim=sim.out; [ "$name" = p8bench ] && sim=sim8.out
    cp "$mem" "$WORK/program.mem"
    (cd "$WORK" && vvp -n "$sim" > "$name.log" 2>&1)
    grep '^\[' "$WORK/$name.log" > "$WORK/$name.trace"

    cpi=$(grep '^CPI' "$WORK/$name.log" | awk '{print $2}')
    status=""
    # No CPI line means the testbench's watchdog stopped a frozen run.
    if grep -q "did not halt" "$WORK/$name.log" || [ -z "$cpi" ]; then status="HANG"; fi
    grep -q " TRAP" "$WORK/$name.trace" && status="$status TRAP"
    if [ "$name" = p8bench ] || [ "$name" = ras_test ]; then
        if tail -2 "$WORK/$name.trace" | grep -q "w\[10\]=00000001"; then
            status="$status PASS"; else status="$status FAIL"; fi
    fi
    if [ "$LABEL" != baseline ] && [ -f "$BASE_RESULTS/$name.trace" ]; then
        if cmp -s "$BASE_RESULTS/$name.trace" "$WORK/$name.trace"; then
            status="$status SAME"; else status="$status DIFF"; fi
    fi
    printf "%-22s %-10s %s\n" "$name" "${cpi:-?}" "$status"
done | tee "$WORK/summary.txt"
