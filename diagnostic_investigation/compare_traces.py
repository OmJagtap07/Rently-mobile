import json

with open(r'D:\My Android Project\Rently\diagnostic_investigation\successful_trace.json', 'r') as f:
    succ = json.load(f)

with open(r'D:\My Android Project\Rently\diagnostic_investigation\failing_trace.json', 'r') as f:
    fail = json.load(f)

print(f"Successful events count: {succ['eventCount']}")
print(f"Failing events count: {fail['eventCount']}")

succ_events = succ['events']
fail_events = fail['events']

print("\n--- EVENT-BY-EVENT COMPARISON ---")
max_len = max(len(succ_events), len(fail_events))
first_divergence = None

for i in range(max_len):
    s = succ_events[i] if i < len(succ_events) else None
    f = fail_events[i] if i < len(fail_events) else None
    
    s_name = s['eventName'] if s else '<none>'
    f_name = f['eventName'] if f else '<none>'
    s_query = s.get('details', {}).get('queryName', '') if s else ''
    f_query = f.get('details', {}).get('queryName', '') if f else ''
    
    match = (s_name == f_name and s_query == f_query)
    match_str = "MATCH" if match else "DIVERGENCE"
    
    print(f"[{i:02d}] {match_str:11s} | SUCCESS: {s_name} ({s_query}) | FAIL: {f_name} ({f_query})")
    
    if not match and first_divergence is None:
        first_divergence = (i, s, f)

if first_divergence:
    idx, s, f = first_divergence
    print("\n=== FIRST DIVERGENCE FOUND ===")
    print(f"Index: {idx}")
    print(f"Success event: {json.dumps(s, indent=2)}")
    print(f"Failing event: {json.dumps(f, indent=2)}")

