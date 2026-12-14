import time,json
from pathlib import Path
root=Path('stage-service/logs');start=time.monotonic();stream=None;pending='';rows=[];diagnostics=[];path=None
while time.monotonic()-start<90:
 if stream is None:
  candidates=list(root.glob('*49305-state.jsonl'))
  if candidates:
   path=max(candidates,key=lambda p:p.stat().st_mtime);stream=path.open('r',encoding='utf-8',errors='replace')
 if stream:
  chunk=stream.read()
  if chunk:
   pending+=chunk;parts=pending.split('\n');pending=parts.pop()
   for line in parts:
    try:r=json.loads(line)
    except json.JSONDecodeError:continue
    if r.get('type')=='state':rows.append(r)
    elif r.get('type')=='diagnostic':diagnostics.append(r)
 time.sleep(.25)
if stream:stream.close()
if not rows:raise SystemExit('No telemetry read')
first=rows[0]['service_ms'];stable=[r for r in rows if r['service_ms']>=first+5000]
bad=[r for r in stable if not r.get('connected') or not r.get('valid')]
sessions=set(r['session'] for r in stable);gaps=[b['service_ms']-a['service_ms'] for a,b in zip(stable,stable[1:])]
report={'log':str(path),'observed_wall_seconds':round(time.monotonic()-start,1),'observed_service_seconds':round((rows[-1]['service_ms']-first)/1000,1),'state_frames':len(rows),'post_warmup_frames':len(stable),'post_warmup_invalid_frames':len(bad),'post_warmup_sessions':len(sessions),'largest_published_gap_ms':round(max(gaps,default=0),2),'max_position_age_ms':round(max((r.get('position_age_ms') or 0) for r in stable),2),'max_status_age_ms':round(max((r.get('status_age_ms') or 0) for r in stable),2),'diagnostic_drop_records':diagnostics,'latest_position_um':rows[-1].get('reported_xy_um'),'latest_moving':rows[-1].get('moving'),'errors':list(set(r.get('error','') for r in bad))}
Path('build/stage-async-live-observation.json').write_text(json.dumps(report,indent=2),encoding='utf-8');print(json.dumps(report,indent=2),flush=True)
