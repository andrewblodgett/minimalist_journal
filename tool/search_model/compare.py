"""Compares small embedding models on made-up journal entries, each query
labelled with the entries it should find. This is how gte-small was chosen.

CANDIDATES_DIR holds one folder per model, named as in MODELS below, each with
tokenizer.json and onnx/model.onnx from Hugging Face:

    pip install onnxruntime tokenizers numpy
    python3 tool/search_model/compare.py CANDIDATES_DIR test/data/search_quality.json

It prints each model's mean reciprocal rank (1 when the first result is
right, 1/2 when the second is, and so on), how often the right entry came
first and in the top three, and the queries it got wrong. On 2026-12-10:

    arctic-embed-xs            MRR 0.720  top1 14/24  top3 20/24
    snowflake-arctic-embed-s   MRR 0.783  top1 17/24  top3 20/24
    bge-small-en-v1.5          MRR 0.831  top1 18/24  top3 21/24
    all-MiniLM-L6-v2           MRR 0.792  top1 17/24  top3 20/24
    all-MiniLM-L12-v2          MRR 0.798  top1 16/24  top3 22/24
    gte-small                  MRR 0.904  top1 20/24  top3 23/24
"""
import json
import sys
import numpy as np
import onnxruntime
from tokenizers import Tokenizer

QUALITY = json.load(open(sys.argv[2]))
ENTRIES = QUALITY['entries']
QUERIES = {query: set(relevant) for query, relevant in QUALITY['queries'].items()}
MODELS = {  # name: (pooling, query prefix, passage prefix)
    'arctic-embed-xs': ('cls', 'Represent this sentence for searching relevant passages: ', ''),
    'snowflake-arctic-embed-s': ('cls', 'Represent this sentence for searching relevant passages: ', ''),
    'bge-small-en-v1.5': ('cls', 'Represent this sentence for searching relevant passages: ', ''),
    'all-MiniLM-L6-v2': ('mean', '', ''),
    'all-MiniLM-L12-v2': ('mean', '', ''),
    'gte-small': ('mean', '', ''),
}

def embedder(folder, pooling):
    tokenizer = Tokenizer.from_file(f'{folder}/tokenizer.json')
    tokenizer.no_padding(); tokenizer.no_truncation()
    session = onnxruntime.InferenceSession(f'{folder}/onnx/model.onnx')
    names = [i.name for i in session.get_inputs()]
    def embed(text):
        ids = np.array([tokenizer.encode(text).ids[:512]], dtype=np.int64)
        feeds = {'input_ids': ids, 'attention_mask': np.ones_like(ids)}
        if 'token_type_ids' in names: feeds['token_type_ids'] = np.zeros_like(ids)
        hidden = session.run(None, feeds)[0][0]
        v = hidden[0] if pooling == 'cls' else hidden.mean(axis=0)
        return v / np.linalg.norm(v)
    return embed

for name, (pooling, qp, pp) in MODELS.items():
    embed = embedder(f'{sys.argv[1]}/{name}', pooling)
    keys = list(ENTRIES)
    docs = np.array([embed(pp + ENTRIES[k]) for k in keys])
    rr, top1, top3, gaps = [], 0, 0, []
    misses = []
    for query, relevant in QUERIES.items():
        scores = docs @ embed(qp + query)
        order = [keys[i] for i in np.argsort(-scores)]
        first = next(i for i, k in enumerate(order) if k in relevant)
        rr.append(1 / (first + 1)); top1 += first == 0; top3 += first < 3
        if first > 0: misses.append(f'{query}->{order[0]}')
        ranked = np.sort(scores)[::-1]
        gaps.append((ranked[0], np.median(ranked)))
    best, median = np.mean([g[0] for g in gaps]), np.mean([g[1] for g in gaps])
    print(f'{name:26} MRR {np.mean(rr):.3f}  top1 {top1}/{len(QUERIES)}  top3 {top3}/{len(QUERIES)}  best {best:.2f} vs median {median:.2f}')
    print('    misses:', '; '.join(misses))
