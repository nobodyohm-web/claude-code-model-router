#!/usr/bin/env python3
"""Train the prompt classifier: tools/corpus/train.jsonl -> config/model.json.

Softmax regression on word features, standard library only. The features come from bin/features.jq,
the file the hook uses, so training and run time cannot drift apart. Never add the held-out files
to the training file: they are what tests/router.bats judges the model on.
"""
import collections, json, math, pathlib, random, subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLASSES = ["search", "mechanical", "standard", "hard", "complex", "none"]
MIN_COUNT, DECAY, EPOCHS, RATE, SEED = 3, 1e-3, 25, 2.0, 1

text = (ROOT / "tools/corpus/train.jsonl").read_text(encoding="utf-8")
labels = [CLASSES.index(json.loads(line)["label"]) for line in text.splitlines()]
out = subprocess.run(["jq", "-c", "-L", str(ROOT / "bin"), 'include "features"; .prompt | features'],
                     input=text, capture_output=True, text=True, encoding="utf-8", check=True).stdout
rows = [json.loads(line) for line in out.splitlines()]
counts = collections.Counter(f for row in rows for f in row)
rows = [[f for f in row if counts[f] >= MIN_COUNT] for row in rows]

n = range(len(CLASSES))
weights = {f: [0.0] * len(CLASSES) for row in rows for f in row}
bias = [0.0] * len(CLASSES)
rng, order = random.Random(SEED), list(range(len(rows)))
for epoch in range(EPOCHS):
    rng.shuffle(order)
    step = RATE / (1 + epoch * 0.1)
    for i in order:
        ws = [weights[f] for f in rows[i]]
        k = 1 / math.sqrt(max(1, len(ws)))
        z = [bias[c] + k * sum(w[c] for w in ws) for c in n]
        e = [math.exp(v - max(z)) for v in z]
        for c in n:
            g = e[c] / sum(e) - (c == labels[i])
            bias[c] -= step * 0.05 * g
            for w in ws:
                w[c] -= step * (k * g + DECAY * w[c])

lines = [f"    {json.dumps(f)}: {json.dumps([round(v, 2) for v in w])}" for f, w in sorted(weights.items())]
(ROOT / "config/model.json").write_text(
    '{\n  "classes": %s,\n  "bias": %s,\n  "weights": {\n%s\n  }\n}\n'
    % (json.dumps(CLASSES), json.dumps([round(b, 3) for b in bias]), ",\n".join(lines)), encoding="utf-8", newline="\n")
print(f"{len(rows)} prompts, {len(weights)} features -> config/model.json")
