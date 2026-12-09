# Held-out compiler review

Both instruction sets accepted all five clean changes and rejected all five faulty changes. The shorter instructions reduced median token use by 16.7%. The target was at least 20% and fewer severe false accepts. These results support keeping the current instructions.

| Measure | Current instructions | Short instructions and calculated receipts |
| --- | ---: | ---: |
| False accepts / faulty cases | 0 / 5 | 0 / 5 |
| False rejects / clean cases | 0 / 5 | 0 / 5 |
| Contract / ownership / native execution / observable behavior, correct out of 10 | 9 / 10 / 10 / 10 | 9 / 10 / 10 / 10 |
| Median input plus output tokens | 14,751 | 12,287.5 |
| P90 input plus output tokens | 14,805 | 12,324 |
| Elapsed seconds across ten sessions | 98.82 | 110.02 |

The December 9, 2026 pilot used ten synthetic change packets grounded in dartc's contracts, with five clean controls. They cover an SDK-specific oracle, permitted display order, silent fallback, lost field effects, a workload mix hiding a regression, compile-only receipts, regular GC and signed overflow. Both arms received the same patches and observations. The baseline received the repository instructions, codegen skill and CodeRabbit configuration. The short arm received its short instruction and a receipt calculated from the same backend, execution and timing data. [Packets](packets.json) · [Scoring key](key.json)

Each packet went to two fresh, tool-free `gpt-6.2-sol` sessions with low reasoning effort, read-only permissions, one turn, a 180-second limit and the same response schema. A seeded shuffle and alternating arm order limit ordering effects. The answer key stayed outside the model input. An initial recorder trial discarded an unclassified CLI event. The balanced ten-packet set was fixed before inspecting scored answers. Token totals include cached input at face value. P90 uses the nearest rank. [Recorded answers, elapsed time and usage](results.jsonl)

On `e28` both reviewers identified strict SSA ownership. Both distinguished the computed value from a requirement to print it. The frozen key treats printing as required, although the packet omits the caller's print statement. The contract score includes this ambiguous item. Measuring a reduction in severe false accepts requires examples that the baseline actually accepts.

To repeat the paid evaluation with an authorized Codex account on macOS, run `python3 -B bench/review/evaluate.py /tmp/review.json` with a fresh output path. The adjacent JSONL journal preserves completed trials. [Evaluator](evaluate.py)
