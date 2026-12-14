from pathlib import Path
import json,collections
p=max(Path('stage-service/logs').glob('*49305-state.jsonl'),key=lambda p:p.stat().st_mtime)
rows=[]
for line in p.read_text(encoding='utf-8',errors='replace').splitlines():
 try:rows.append(json.loads(line))
 except json.JSONDecodeError:pass
states=[r for r in rows if r.get('type')=='state'];events=[r for r in rows if r.get('type')!='state']
print('log',p.name,'bytes',p.stat().st_size,'states',len(states),'events',len(events))
print('flags',collections.Counter((r.get('connected'),r.get('valid'),r.get('error','')) for r in states))
if states:
 print('latest',{k:states[-1].get(k) for k in ['session','sequence','service_ms','connected','valid','moving','active_id','position_age_ms','status_age_ms','error']})
 print('max_ages',{k:max((r.get(k) or 0) for r in states) for k in ['position_age_ms','status_age_ms']})
 print('largest_gaps_ms',sorted([b['service_ms']-a['service_ms'] for a,b in zip(states,states[1:])],reverse=True)[:8])
 bad=[r for r in states if not r.get('valid') or not r.get('connected') or r.get('error')]
 print('bad_samples',[{k:r.get(k) for k in ['service_ms','connected','valid','error','position_age_ms']} for r in bad[-10:]])
 print('events',events[-5:])

