# Jeqy execution flow

![The .name filter compiles into an AST. Evaluation reads {"name":"Ada"} and emits "Ada". The proposed input loop restores the transient arena checkpoint before reading the next input.](execution-flow.svg)

Jeqy compiles the filter once and reuses its abstract syntax tree (AST) for each input. At startup, it allocates the input reader and its byte buffer in the permanent arena. The AST lives in the transient arena before the checkpoint, so it stays in place during collection. [CLI startup](../../src/cli.ll#L1389), [reader allocation](../../src/input.ll#L94), [collection boundary](../../src/memory.ll#L361).

The return arrow shows a proposed per-input rewind. In the current CLI, evaluation returns directly to the reader after emitting any results. The collector uses the checkpoint when it runs during evaluation. [Input loop](../../src/cli.ll#L1455), [collector trigger](../../src/iterate.ll#L333), [rewind](../../src/memory.ll#L632).
