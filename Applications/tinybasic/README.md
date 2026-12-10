# Palo Alto Tiny BASIC for Fuzix

`tbasic` is an implementation of Palo Alto Tiny BASIC, the language
Li-Chen Wang published in Dr. Dobb's Journal in May 1976 ("@COPYLEFT ALL
WRONGS RESERVED") and put in the public domain. TRS-80 Level I BASIC was
derived from it. This version has a long history, has seen many iterations
and is written in Z80 assembler and talks to the Fuzix kernel directly,
so the whole program is under 5K and most of the 32K process is left for
BASIC (`SIZE` shows about 26K free on the Model II).

It is the same program as NBASIC, the version for MyDOS/80: the same code,
labels, tables and messages. Only the interface is different: where NBASIC
asks MyDOS/80 for a service (`LD A,service` / `CALL svc`), `svc` here does
the same with Fuzix system calls (see "The Fuzix interface" in `tbasic.s`).

```
tbasic            start it
tbasic game.bas   load a program and run it
```

## The language

- Numbers are 16 bit integers. Variables are the letters `A` to `Z`;
  `@(n)` is an array that uses the free memory.
- Lines start with a number. Several statements on a line are separated
  by `;`.
- Keywords may be shortened with a full stop: `P.` is `PRINT`, `G.` is
  `GOTO`, `GOS.` is `GOSUB`, `N.` is `NEXT`, `IN.` is `INPUT`.
- Letters are made capitals, except inside quotes.

| Statement                    | Meaning                                    |
|------------------------------|--------------------------------------------|
| `LET A=1` or `A=1`           | assignment, also `A=1, B=2`                |
| `PRINT "A=", A, #3, B,`      | `,` between items, `#n` sets the width of numbers, a `,` at the end stays on the line |
| `INPUT A, "NAME"N`           | the input is an expression                 |
| `IF A>B PRINT "X"`           | the rest of the line runs if true (`THEN` is allowed, `THEN 100` jumps) |
| `GOTO 100`, `GOSUB 100`, `RETURN` | the line number may be an expression |
| `FOR I=1 TO 10 STEP 2` ... `NEXT I` |                                     |
| `REM`, `STOP`, `END`         |                                            |
| `POKE address, value`        | store a byte                               |
| `LIST [n]`, `RUN`, `NEW`     |                                            |
| `SAVE "file"`, `LOAD "file"`, `BYE` | `.BAS` is added to a name without an extension |

Operators: `+ - * /` and the relations `= # > < >= <=` (`#` and `<>` are
not equal), which give 1 or 0. Functions: `RND(n)` (1 to n), `ABS(n)`,
`SIZE` (free memory), `PEEK(address)` and `USR(address)` (calls machine
code, the result is in HL).

Errors: `WHAT?` (not understood), `HOW?` (cannot be done, for instance
an overflow or a missing line) and `SORRY` (out of memory), followed by
the line with a `?` where it went wrong. A wrong answer to `INPUT` asks
again. File errors show the Fuzix error number and its meaning.

BREAK (Ctrl-C) stops a running program or a listing (`BREAK IN 10`);
another key pauses until the next one. Without a terminal (input from a
pipe) the lines are read as they come and the end of the input ends
`tbasic`.

```
10 PRINT "GUESS A NUMBER FROM 1 TO 100"
20 N=RND(100); T=0
30 INPUT "YOUR GUESS"G; T=T+1
40 IF G<N PRINT "HIGHER"; GOTO 30
50 IF G>N PRINT "LOWER"; GOTO 30
60 PRINT "RIGHT IN ", T, " GUESSES"
```

## Licence

MIT, see `LICENCE`. The language follows Li-Chen Wang's Palo Alto Tiny
BASIC.
