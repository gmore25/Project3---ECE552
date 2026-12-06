# Project 8 local test kit

Runs all 25 course test programs plus `p8bench` (a stand-in for the hidden
benchmark) on any version of your processor, and prints CPI + status.

## One-time setup
- `iverilog --version` must work (Mac: `brew install icarus-verilog`,
  Ubuntu/WSL: `sudo apt install iverilog`)
- Docker must be running (the course assembler runs in it)
- `xxd` (comes with vim; Ubuntu: `sudo apt install xxd`)

## Use
```sh
cd p8_test_kit
./run_tests.sh designs/baseline     # ALWAYS run this first: it records reference traces
./run_tests.sh designs/step1
./run_tests.sh designs/step2
```
Each run prints a table and saves it to `results/<version>/summary.txt`.
Full simulator output per test is in `results/<version>/<test>.log`.

## Reading the status column
| Status | Meaning |
|---|---|
| `SAME` | Every retired instruction matches the baseline exactly -> correct |
| `DIFF` | The instruction trace differs from baseline -> this version has a bug |
| `HANG` | Never reached `ebreak` (stuck pipeline) |
| `TRAP` | An instruction trapped |
| `PASS` / `FAIL` | p8bench's own answer check |

The trace comparison works because the instruction-by-instruction results must
be identical no matter how fast the processor is: only the cycle count changes.

## p8bench
`tests/p8bench.asm` has the four parts the spec describes: a streaming pass
over an 8 KB array, four addresses fighting over one cache set, insertion sort +
binary search on random data, and an 8x8 matrix multiply. It runs on
`tb_p8.v`, which is your `tb.v` with 64 KB data memory and a 3M-cycle limit.
Its CPI won't equal the hidden benchmark's, but it moves the same way, so use
it for before/after comparisons in your report.

## Adding a new version
Copy a folder in `designs/` (e.g. `designs/step3`), change the files, run
`./run_tests.sh designs/step3`.
