"""usage: py -3 -I rp-mkrun.py <round dir F:/...> <out name> <run_dir name> <profile_hash|pilot> <td|pilot> [ledger.json]
Research-pilot run.json on F36: the study run shape (no purpose), quota profile pilot, plan_v true, monitor 300.
'pilot' takes the engineering pins of values.txt (a provisional plan only); the research run takes $RR/PROFILE_DIGEST and $RR/TD.
ledger.json, when given, is the ledger object of the report (path, ledger_id, cap, min per unit, checkpoint, final)."""
import hashlib, json, re, sys
GUEST_IP = re.findall(r'^GUEST_IP=([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)$', open('F:/trust-boundary/.local/f36-devloop/isolation/isolation.conf', encoding='utf-8').read(), re.M)
assert len(GUEST_IP) == 1, 'isolation.conf must hold exactly one GUEST_IP (pinned, 2026-12-01)'
GUEST_IP = GUEST_IP[0]
M = sys.argv[1].replace(chr(92), '/'); out, run_dir, prof, td = sys.argv[2:6]
ledger = json.load(open(sys.argv[6], encoding='utf-8')) if len(sys.argv) > 6 else 'synthetic-empty'
ref = json.load(open('F:/trust-boundary/.local/round-rehearsal-dev-02-f30/run.json'))  # constant fields: admission_policy, evq_obligations
d = json.load(open(f'{M}/vals/ga-run.json'))
vals = dict(l.split('=', 1) for l in open(f'{M}/vals/values.txt').read().splitlines() if '=' in l and not l.startswith(('passed', 'not_', 'unmapped', 'cells', 'complete')))
assert vals['FROZEN-COMMIT'] == '3a2da8a46bd1ac1df5f38298de479d91f3a70695', vals['FROZEN-COMMIT']
assert d.get('freeze_commit') == vals['FROZEN-COMMIT'], d.get('freeze_commit')
assert d.get('v_image_digest') == vals['IMGDIGEST'], (d.get('v_image_digest'), vals['IMGDIGEST'])
ev = open(f'{M}/inputs/evq_results.json', 'rb').read()
d.update({
    'manifest': f'{M}/inputs/manifest.json', 'quota_profile': 'pilot', 'evq_obligations': ref['evq_obligations'],
    'artifacts_dir': f'{M}/inputs/artifacts', 'only_cases': [], 'admission_policy': ref['admission_policy'],
    'route_report': f'{M}/inputs/route_report.json',
    'evq_results': {'path': f'{M}/inputs/evq_results.json', 'sha256': 'sha256:' + hashlib.sha256(ev).hexdigest()},
    'ledger': ledger, 'run_dir': f'{M}/runs/{run_dir}', 'plan_v': True,
    'ssh': {'path': 'C:/Program Files/Git/usr/bin/ssh.exe', 'known_hosts': f'{M}/known_hosts', 'host': GUEST_IP, 'host_key_alias': '172.18.155.19',
            'client': {'user': 'root', 'key': 'F:/trust-boundary/.local/secrets/abi8-forced/cl.key'},
            'evidence': {'user': 'root', 'key': 'F:/trust-boundary/.local/secrets/abi8-forced/ev.key'},
            'trial': {'user': 'root', 'key': 'F:/trust-boundary/.local/secrets/abi8-forced/tr.key'}},
    'proc': {'cell_uid': 1000, 'cell_gid': 1000, 'monitor_seconds': 300, 'teardown_grace_seconds': 30, 'authorized_sockets': [], 'drain_grace_seconds': 10},
})
d['pins']['profile_hash'] = vals['pilot/PROFILE_DIGEST'] if prof == 'pilot' else prof
d['pins']['containment_profile_digest'] = vals['pilot/TD'] if td == 'pilot' else td
assert 'purpose' not in d
json.dump(d, open(f'{M}/{out}', 'w', newline='\n'), indent=2); open(f'{M}/{out}', 'a').write('\n')
print(out, 'written', {k: d['pins'][k] for k in ('profile_hash', 'containment_profile_digest', 'runner_digest')}, 'plan_v', d['plan_v'],
      'v_image', d['v_image_digest'][:19], 'ledger', 'object' if isinstance(ledger, dict) else ledger, 'run_dir', d['run_dir'])
