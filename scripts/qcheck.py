#!/usr/bin/env python3
"""Quick quality spot-check against a running llama-server (OpenAI API).
40 GSM8K math, 12 small coding tasks (run against asserts), 8 tool-call prompts.
Not a benchmark: a sanity check that a low-bit quant has not fallen apart.
env: PORT (9999), KW (chat_template_kwargs JSON), MAXTOK (3000), PAR (4)"""
import json, os, re, subprocess, sys, tempfile, urllib.request, concurrent.futures as cf
PORT = os.environ.get("PORT", "9999"); KW = json.loads(os.environ.get("KW", "{}"))
MAXTOK = int(os.environ.get("MAXTOK", "3000")); PAR = int(os.environ.get("PAR", "4"))
HERE = os.path.dirname(os.path.abspath(__file__))

TOK = []

def chat(messages, tools=None):
    body = {"messages": messages, "max_tokens": MAXTOK, "temperature": 0.2, "seed": 1,
            "chat_template_kwargs": KW}
    if tools: body["tools"] = tools
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/chat/completions",
                                 json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=900) as r:
        d = json.load(r); TOK.append(d.get("usage", {}).get("completion_tokens", 0))
        return d["choices"][0]["message"]

def num(s):
    try: return float(s.replace(",", "").replace("$", "").strip().rstrip("."))
    except Exception: return None

def math_item(it):
    q, a = it["question"], num(it["answer"].split("####")[-1])
    c = chat([{"role": "user", "content": q + "\n\nSolve it. End your reply with a final line 'ANSWER: <number>'."}]).get("content") or ""
    m = re.findall(r"ANSWER:\s*\**\s*\$?([-\d,\.]+)", c)
    return m and num(m[-1]) is not None and abs(num(m[-1]) - a) < 1e-6

CODE = [
 ("is_palindrome(s)", "True if s reads the same backwards, ignoring case and non-alphanumeric characters",
  ["is_palindrome('A man, a plan, a canal: Panama')", "not is_palindrome('race a car')", "is_palindrome('')"]),
 ("fizzbuzz(n)", "list of strings for 1..n with Fizz/Buzz/FizzBuzz rules",
  ["fizzbuzz(5)==['1','2','Fizz','4','Buzz']", "fizzbuzz(15)[-1]=='FizzBuzz'"]),
 ("flatten(xs)", "flatten arbitrarily nested lists into one list",
  ["flatten([1,[2,[3,[4]],5]])==[1,2,3,4,5]", "flatten([])==[]"]),
 ("roman_to_int(s)", "convert a Roman numeral string to an integer",
  ["roman_to_int('MCMXCIV')==1994", "roman_to_int('LVIII')==58", "roman_to_int('IV')==4"]),
 ("merge_intervals(iv)", "merge overlapping [start,end] intervals, return sorted list of lists",
  ["merge_intervals([[1,3],[2,6],[8,10],[15,18]])==[[1,6],[8,10],[15,18]]", "merge_intervals([[1,4],[4,5]])==[[1,5]]"]),
 ("word_freq(text)", "dict of lowercase word -> count, words are runs of letters",
  ["word_freq('The cat and the hat.')=={'the':2,'cat':1,'and':1,'hat':1}"]),
 ("two_sum(nums, target)", "indices [i,j] with i<j of the two numbers adding to target",
  ["two_sum([2,7,11,15],9)==[0,1]", "two_sum([3,2,4],6)==[1,2]"]),
 ("is_valid_parens(s)", "True if the brackets ()[]{} in s are balanced and properly nested",
  ["is_valid_parens('()[]{}')", "not is_valid_parens('(]')", "is_valid_parens('{[]}')"]),
 ("lcs_len(a, b)", "length of the longest common subsequence of strings a and b",
  ["lcs_len('abcde','ace')==3", "lcs_len('abc','def')==0"]),
 ("primes_upto(n)", "sorted list of primes <= n",
  ["primes_upto(20)==[2,3,5,7,11,13,17,19]", "primes_upto(1)==[]"]),
 ("rotate_matrix(m)", "rotate a square matrix (list of lists) 90 degrees clockwise, return new matrix",
  ["rotate_matrix([[1,2],[3,4]])==[[3,1],[4,2]]"]),
 ("compress(s)", "run-length encode: 'aaabcc' -> 'a3b1c2'",
  ["compress('aaabcc')=='a3b1c2'", "compress('')==''"]),
]
def code_item(t):
    sig, desc, tests = t
    c = chat([{"role": "user", "content": f"Write a Python function `{sig}` that returns the {desc}. Reply with one ```python code block only."}]).get("content") or ""
    blocks = re.findall(r"```(?:python)?\n(.*?)```", c, re.S)
    if not blocks: return False
    src = blocks[-1] + "\n" + "\n".join(f"assert {x}" for x in tests) + "\n"
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.py"); open(p, "w").write(src)
        try: return subprocess.run([sys.executable, "-I", p], cwd=d, capture_output=True, timeout=10).returncode == 0
        except subprocess.TimeoutExpired: return False

TOOLS = [
 {"type": "function", "function": {"name": "get_weather", "description": "Current weather for a city",
   "parameters": {"type": "object", "properties": {"city": {"type": "string"}, "unit": {"type": "string", "enum": ["c", "f"]}}, "required": ["city"]}}},
 {"type": "function", "function": {"name": "create_event", "description": "Add a calendar event",
   "parameters": {"type": "object", "properties": {"title": {"type": "string"}, "date": {"type": "string", "description": "YYYY-MM-DD"}, "time": {"type": "string", "description": "HH:MM 24h"}}, "required": ["title", "date"]}}},
 {"type": "function", "function": {"name": "convert_currency", "description": "Convert an amount between currencies",
   "parameters": {"type": "object", "properties": {"amount": {"type": "number"}, "from": {"type": "string"}, "to": {"type": "string"}}, "required": ["amount", "from", "to"]}}},
]
TOOLQ = [
 ("What's the weather in Paris in celsius?", "get_weather", lambda a: "paris" in str(a.get("city", "")).lower()),
 ("Is it raining in Tokyo right now?", "get_weather", lambda a: "tokyo" in str(a.get("city", "")).lower()),
 ("Put 'Dentist' on my calendar for 2027-01-15 at 14:30.", "create_event", lambda a: a.get("date") == "2027-01-15" and "14:30" in str(a.get("time", ""))),
 ("Schedule a team sync on 2027-02-03.", "create_event", lambda a: a.get("date") == "2027-02-03"),
 ("How much is 250 US dollars in euros?", "convert_currency", lambda a: float(a.get("amount", 0)) == 250 and "usd" in str(a.get("from", "")).lower()),
 ("Convert 1200 JPY to GBP.", "convert_currency", lambda a: float(a.get("amount", 0)) == 1200 and "jpy" in str(a.get("from", "")).lower()),
 ("Tell me a one-line joke about cats.", None, None),
 ("What is 17 times 3?", None, None),
]
def tool_item(t):
    q, name, ok = t
    m = chat([{"role": "user", "content": q}], TOOLS)
    calls = m.get("tool_calls") or []
    if name is None: return not calls
    if len(calls) != 1 or calls[0]["function"]["name"] != name: return False
    try: return bool(ok(json.loads(calls[0]["function"]["arguments"])))
    except Exception: return False

GSM = os.path.join(HERE, "gsm8k-test-40.jsonl")
if not os.path.exists(GSM):  # GSM8K test split, MIT license (openai/grade-school-math)
    url = "https://raw.githubusercontent.com/openai/grade-school-math/master/grade_school_math/data/test.jsonl"
    with urllib.request.urlopen(url, timeout=60) as r:
        open(GSM, "w").write("\n".join(r.read().decode().splitlines()[:40]) + "\n")
gsm = [json.loads(l) for l in open(GSM)][:40]
res = {}
with cf.ThreadPoolExecutor(PAR) as ex:
    for k, fn, items in (("math", math_item, gsm), ("code", code_item, CODE), ("tools", tool_item, TOOLQ)):
        r = list(ex.map(fn, items))
        res[k] = f"{sum(bool(v) for v in r)}/{len(r)}"
print("  completion tokens:", sum(TOK), "over", len(TOK), "requests")
print("  quality:", "  ".join(f"{k} {v}" for k, v in res.items()))
