# Same token-id prompt, 256 greedy tokens, on a running llama-server (port 9999).
# Usage: same-prompt.py IDS_FILE LABEL   (IDS_FILE: comma-separated token ids)
import json,sys,urllib.request
ids=[int(x) for x in open(sys.argv[1]).read().split(",")]
r=urllib.request.Request("http://127.0.0.1:9999/completion",json.dumps({"prompt":ids,"n_predict":256,"temperature":0,"cache_prompt":False}).encode(),{"Content-Type":"application/json"})
t=json.load(urllib.request.urlopen(r,timeout=300))["timings"]
print(sys.argv[2],"prompt",t["prompt_n"],round(t["prompt_per_second"],1),"tok/s | gen",t["predicted_n"],round(t["predicted_per_second"],1))
