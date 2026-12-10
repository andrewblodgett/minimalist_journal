"""Writes test/data/search_model_reference.json: token ids from Hugging
Face's tokenizer and embeddings from the model's own ONNX export, run by ONNX
Runtime, for the Dart port to match (test/core/search_model_test.dart).

MODEL_DIR holds the pinned revision's tokenizer.json, 1_Pooling/config.json
and onnx/model.onnx:

    pip install onnxruntime tokenizers numpy
    python3 tool/search_model/reference.py MODEL_DIR test/data/search_model_reference.json
"""
import json, sys
import numpy as np
import onnxruntime
from tokenizers import Tokenizer

model_dir, out = sys.argv[1], sys.argv[2]
pooling = json.load(open(f'{model_dir}/1_Pooling/config.json'))
mean = pooling['pooling_mode_mean_tokens']
tokenizer = Tokenizer.from_file(f'{model_dir}/tokenizer.json')
tokenizer.no_padding()  # one text at a time, as the journal runs them
tokenizer.no_truncation()
session = onnxruntime.InferenceSession(f'{model_dir}/onnx/model.onnx')

texts = [
    'Walked along the river after dinner; the light on the water was unreal.',
    "I can't stop thinking about the interview tomorrow. What if I freeze?",
    'Café au lait with Zoë at the naïve little bistro — très bien!',
    'Mom called. We talked for two hours about Grandpa\'s garden & the tomatoes.',
    'unbelievably   tired\ttoday,\nslept 4h. ugh!!!',
    '東京で寿司を食べた. Ελληνικά. Привет мир. 한국어 문장',
    'Supercalifragilisticexpialidocious antidisestablishmentarianism',
    'e-mail me at someone@example.com or visit https://example.org/a_b?c=d',
    '',
    'x' * 120 + ' tail',
    'times I felt anxious about work',
    'a happy day outdoors',
]
records = []
for text in texts:
    encoding = tokenizer.encode(text)
    ids = np.array([encoding.ids], dtype=np.int64)
    feeds = {'input_ids': ids, 'attention_mask': np.ones_like(ids)}
    if 'token_type_ids' in [i.name for i in session.get_inputs()]:
        feeds['token_type_ids'] = np.zeros_like(ids)
    hidden = session.run(None, feeds)[0][0]
    pooled = hidden.mean(axis=0) if mean else hidden[0]
    pooled /= np.linalg.norm(pooled)
    records.append({'text': text, 'ids': encoding.ids, 'embedding': [round(float(v), 7) for v in pooled]})
json.dump(records, open(out, 'w'))
e = np.array([r['embedding'] for r in records])
print('similarities of the two queries to the first four texts:')
print(np.round(e[-2:] @ e[:4].T, 3))
for r in records[:9]:
    print(len(r['ids']), tokenizer.decode(r['ids'], skip_special_tokens=False)[:90])
