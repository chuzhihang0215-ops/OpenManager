import base64, json, subprocess, sys, time, urllib.request, urllib.error, os, threading
URL = 'http://127.0.0.1:38765/mcp'
FAILED = []
def adb(*a): return subprocess.run(['adb', 'shell', *a], capture_output=True, text=True).stdout
def rpc(key, method, params=None, timeout=300):
    head = {'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream', 'MCP-Protocol-Version': '2025-11-25'}
    if key: head['Authorization'] = 'Bearer ' + key
    r = urllib.request.Request(URL, json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params or {}}).encode(), head)
    with urllib.request.urlopen(r, timeout=timeout) as f: body = f.read().decode()
    if body.lstrip().startswith('{'): return json.loads(body)
    return [json.loads(l[5:]) for l in body.split('\n') if l.startswith('data:') and l[5:].strip()][-1]
class Bad(Exception): pass
def call(tool, key='full', **args):
    r = rpc(key, 'tools/call', {'name': tool, 'arguments': args})
    if 'error' in r: raise Bad(json.dumps(r['error']))
    r = r['result']; c = r['content'][0]
    if r.get('isError'): raise Bad(c.get('text', ''))
    if c['type'] == 'image': return c
    try: return json.loads(c['text'])
    except ValueError: return c['text']
def check(name, run, want=None):
    t = time.time()
    try: got = run(); ok = want is None or (want(got) if callable(want) else want in (got if isinstance(got, str) else json.dumps(got, ensure_ascii=False)))
    except Exception as e: got = f'{type(e).__name__}: {e}'; ok = False
    s = got if isinstance(got, str) else json.dumps(got, ensure_ascii=False)
    print(('PASS  ' if ok else 'FAIL  ') + f'{name} ({time.time()-t:.1f} s)'); print('      ' + s[:230 if ok else 900].replace('\n', ' ⏎ '), flush=True)
    if not ok: FAILED.append(name)
    return got
def refused(name, run, want=''):
    try: got = run(); print('FAIL  ' + name + ': ' + str(got)[:300]); FAILED.append(name)
    except (Bad, urllib.error.HTTPError) as e:
        ok = want.lower() in str(e).lower(); print(('PASS  ' if ok else 'FAIL  ') + name); print('      ' + str(e)[:250], flush=True)
        if not ok: FAILED.append(name)
D = '/sdcard/om_mcp'
def base():
    refused('without a key it is 401', lambda: rpc(None, 'tools/list'), '401')
    refused('with another key it is 401', lambda: rpc('om_' + '0' * 64, 'tools/list'), '401')
    tools = rpc('full', 'tools/list')['result']['tools']; json.dump(tools, open('out/tools.json', 'w'), indent=1)
    few = [t['name'] for t in rpc('see', 'tools/list')['result']['tools']]
    print('     ', len(tools), 'tools,', len(json.dumps(tools)), 'bytes;', len(few), 'for the one that only sees:', ' '.join(few))
    check('each one sees its tools', lambda: str(len(tools) > 45 and 'file_write' not in few and 'shell_run' not in few and 'process_kill' not in few and 'file_read' in few), 'True')
    refused('and cannot call the others', lambda: call('file_write', 'see', path=D + '/no', content='x'))
def files():
    check('storage_list', lambda: call('storage_list'), '/storage/emulated/0')
    check('file_write', lambda: call('file_write', path=D + '/a/ñandú.txt', content='uno\ndos\ntres\n日本\n'))
    refused('it does not write over it', lambda: call('file_write', path=D + '/a/ñandú.txt', content='x'), 'exists')
    check('file_write appends', lambda: call('file_write', path=D + '/a/ñandú.txt', content='fin\n', mode='append'))
    check('file_edit', lambda: call('file_edit', path=D + '/a/ñandú.txt', old='dos', new='DOS'))
    check('file_read', lambda: call('file_read', path=D + '/a/ñandú.txt'), 'uno\nDOS\ntres\n日本\nfin')
    check('file_read by lines', lambda: call('file_read', path=D + '/a/ñandú.txt', line=2, lines=1), lambda s: s.startswith('DOS\n') and 'tres' not in s)
    check('file_info with hash', lambda: call('file_info', path=D + '/a/ñandú.txt', hash='SHA-256'), 'SHA-256')
    check('file_list', lambda: call('file_list', path=D + '/a'), 'ñandú.txt')
    check('file_search', lambda: call('file_search', path=D, content='DOS'), 'ñandú')
    check('folder_create', lambda: call('folder_create', path=D + '/b/c'))
    check('file_copy a folder', lambda: call('file_copy', **{'from': D + '/a', 'to': D + '/b/a2'}))
    check('file_move', lambda: call('file_move', **{'from': D + '/b/a2/ñandú.txt', 'to': D + '/b/moved.txt'}))
    for kind in ('zip', '7z', 'tar.zst'):
        check('archive_create ' + kind, lambda: call('archive_create', to=f'{D}/t.{kind}', paths=[D + '/a', D + '/b/moved.txt']))
        check('it reads inside', lambda: call('file_read', path=f'{D}/t.{kind}!/a/ñandú.txt'), 'DOS')
        check('archive_extract', lambda: call('archive_extract', path=f'{D}/t.{kind}', to=f'{D}/x_{kind}'))
        check('it is the same', lambda: call('file_read', path=f'{D}/x_{kind}/a/ñandú.txt'), 'DOS')
    Z = D + '/t.zip!/'
    check('it lists inside', lambda: call('file_list', path=Z), 'moved.txt')
    check('it changes inside a ZIP', lambda: call('file_edit', path=Z + 'moved.txt', old='tres', new='TRES'))
    check('and it is read', lambda: call('file_read', path=Z + 'moved.txt'), 'TRES')
    check('it makes a file inside', lambda: call('file_write', path=Z + 'new.txt', content='nuevo'))
    check('it copies one inside', lambda: call('file_copy', **{'from': D + '/a/ñandú.txt', 'to': Z + 'a/other.txt'}))
    check('it copies one out', lambda: call('file_copy', **{'from': Z + 'new.txt', 'to': D + '/out.txt'}))
    check('it deletes inside', lambda: call('file_delete', paths=[Z + 'moved.txt']))
    check('all of it is right', lambda: call('file_search', path=Z, name='*.txt'), lambda r: 'other.txt' in json.dumps(r) and 'new.txt' in json.dumps(r) and 'moved' not in json.dumps(r))
    refused('a 7z is not changed', lambda: call('file_write', path=D + '/t.7z!/n.txt', content='x'))
    subprocess.run(['adb', 'pull', D + '/t.zip', 'out/t.zip'], capture_output=True)
    check('the ZIP is good for others', lambda: subprocess.run(['unzip', '-t', 'out/t.zip'], capture_output=True, text=True).stdout, 'No errors')
    check('file_delete', lambda: call('file_delete', paths=[D + '/b', D + '/x_zip']))
    refused('the storage is not deleted whole', lambda: call('file_delete', paths=['/storage/emulated/0']))
    refused('nor through the other name', lambda: call('file_delete', paths=['/sdcard/']))
    for p in ('/data/data/com.y.om/files', '/data/user/0/com.y.om/no_backup/om_mcp.json', '/proc/self/root/data/data/com.y.om', D + '/../../../data/data/com.y.om', '/data/data/com.y.om/files/x.zip!/a'):
        refused('the private folder is not reached: ' + p, lambda: call('file_list', path=p))
        refused('  nor read', lambda: call('file_read', path=p))
def data():
    check('hex_read', lambda: call('hex_read', path=D + '/a/ñandú.txt', offset='0', length=16), '75 6E 6F 0A')
    check('hex_search', lambda: call('hex_search', path=D + '/a/ñandú.txt', text='DOS'), '0x4')
    refused('hex_write only if it is what there is', lambda: call('hex_write', path=D + '/a/ñandú.txt', offset='4', old='00 00', new='41 42'), '44 4F')
    check('hex_write', lambda: call('hex_write', path=D + '/a/ñandú.txt', offset='0x4', old='44 4F 53', new='53 4F 44'))
    check('it is written', lambda: call('file_read', path=D + '/a/ñandú.txt'), 'SOD')
    check('elf_info', lambda: call('elf_info', path='/system/lib64/libc.so'), 'x86')
    check('sqlite_query', lambda: call('sqlite_query', path=D + '/d.db', sql="select * from t where b like 'x%'"), 'xyz')
    check('sqlite_write', lambda: call('sqlite_write', path=D + '/d.db', sql="insert into t values(3,'a;b'); update t set b='new' where a=1;"), '2 rows')
    check('it is there', lambda: call('sqlite_query', path=D + '/d.db', sql='select a,b from t order by a'), lambda r: r['rows'] == [[1, 'new'], [2, 'zz'], [3, 'a;b']])
    refused('if one fails, none is done', lambda: call('sqlite_write', path=D + '/d.db', sql="delete from t; insert into nothing values(1)"))
    check('nothing was lost', lambda: call('sqlite_query', path=D + '/d.db', sql='select count(*) from t'), '[[3]]')
    for q in ("attach '/data/data/com.y.om/databases/x' as p", "vacuum into '/sdcard/om_mcp/v.db'"):
        refused('not ' + q[:12], lambda: call('sqlite_write', path=D + '/d.db', sql=q), 'not available')
    refused('a query does not write', lambda: call('sqlite_query', path=D + '/d.db', sql='delete from t'))
def code():
    A = D + '/sample.apk'
    check('apk_info', lambda: call('apk_info', path=A), 'lol.om.sample')
    check('the manifest is read as text', lambda: call('file_read', path=A + '!/AndroidManifest.xml'), 'lol.om.sample')
    check('dex_search classes', lambda: call('dex_search', path=A, query='main'), 'Llol/om/sample/Main;')
    check('dex_search texts', lambda: call('dex_search', path=A, query='says hello', **{'in': 'texts'}), 'greeting')
    check('dex_search code', lambda: call('dex_search', path=A, query='FileWriter', **{'in': 'code'}), 'onCreate')
    smali = check('dex_class', lambda: call('dex_class', path=A, **{'class': 'lol.om.sample.Main'}), 'code says hello')
    refused('Java without its plugin says what to do', lambda: call('dex_class', path=A, **{'class': 'lol.om.sample.Main', 'as': 'java'}), 'Java tools')
    check('dex_write', lambda: call('dex_write', path=A, smali=smali.replace('code says hello', 'code says CHANGED')), 'replaced')
    refused('smali with an error says where', lambda: call('dex_write', path=A, smali=smali.replace('return-object', 'return-objetc')))
    check('dex_replace_text', lambda: call('dex_replace_text', path=A, old='code says CHANGED', new='code says twice'))
    r = check('resource_search', lambda: call('resource_search', path=A, query='hello'), 'resource hello')
    v = [x for f in r['found'] for x in f['values'] if x['value'].strip('"') == 'resource hello'][0]
    check('resource_write', lambda: call('resource_write', path=A, text=v['text'], old='resource hello', new='recurso cambiado'))
    check('the manifest is changed', lambda: call('file_edit', path=A + '!/AndroidManifest.xml', old='android:versionName="1"', new='android:versionName="77"'))
    check('apk_sign', lambda: call('apk_sign', path=A, to=D + '/signed.apk'))
    check('it is signed', lambda: call('apk_info', path=D + '/signed.apk'), lambda r: r['signature']['isValid'] and r['version'] == '77')
    check('app_install', lambda: call('app_install', path=D + '/signed.apk'))
    check('app_info', lambda: call('app_info', package='lol.om.sample', components=True), 'lol.om.sample.Main')
    adb('am', 'start', '-n', 'lol.om.sample/.Main'); time.sleep(3)
    check('the changed app runs', lambda: call('log_read', package='lol.om.sample', query='OmSample'), 'code says twice / recurso cambiado')
    check('apk_decode', lambda: call('apk_decode', path=D + '/signed.apk', to=D + '/dec'))
    print('     ', adb('ls', D + '/dec').split())
    check('its text is changed', lambda: call('file_edit', path=D + '/dec/smali/lol/om/sample/Main.smali', old='code says twice', new='code says rebuilt'))
    check('apk_build', lambda: call('apk_build', folder=D + '/dec', to=D + '/built.apk'))
    check('app_install the built one', lambda: call('app_install', path=D + '/built.apk'))
    adb('am', 'start', '-n', 'lol.om.sample/.Main'); time.sleep(3)
    check('the built app runs', lambda: call('log_read', package='lol.om.sample', query='OmSample'), 'code says rebuilt / recurso cambiado')
def system():
    S = 'lol.om.sample'
    check('device_info', lambda: call('device_info'), '"hasRoot": true')
    check('process_list', lambda: call('process_list', query='com.y.om'), 'com.y.om')
    check('app_list', lambda: call('app_list'), S)
    check('shell_run', lambda: call('shell_run', command='echo hola; pwd; id -u'), 'hola')
    check('shell_run root', lambda: call('shell_run', command='id', root=True), 'uid=0')
    check('shell_run python', lambda: call('shell_run', command='python3 -c "print(6*7)"', timeout=120), '42')
    refused('its exit code is told', lambda: call('shell_run', command='echo mal; exit 3'), '[exit 3]')
    refused('a long one is stopped', lambda: call('shell_run', command='sleep 777', timeout=3), 'stopped')
    refused('as root too', lambda: call('shell_run', command='sleep 777', timeout=3, root=True), 'stopped')
    time.sleep(2); check('and nothing of it is left', lambda: adb('pgrep -f "[s]leep 777" | wc -l').strip(), '0')
    check('much output keeps the start and the end', lambda: call('shell_run', command='i=0; while [ $i -lt 30000 ]; do echo line $i; i=$((i+1)); done'), lambda s: 'line 0\n' in s and 'line 29999' in s and len(s) < 70000)
    check('setting_write', lambda: call('setting_write', table='global', name='om_mcp_test', value='7'))
    check('setting_list', lambda: call('setting_list', table='global', query='om_mcp'), '7'); call('setting_write', table='global', name='om_mcp_test')
    img = check('screen_capture', lambda: call('screen_capture'), lambda c: c['type'] == 'image' and len(c['data']) > 3000)
    open('out/capture_by_tool', 'wb').write(base64.b64decode(img['data']))
    check('app_watch_start', lambda: call('app_watch_start', package=S)); time.sleep(4)
    call('app_control', package=S, action='force_stop'); adb('am', 'start', '-n', S + '/.Main'); time.sleep(5)
    check('app_watch_read', lambda: call('app_watch_read', query='om_sample'), 'om_sample.txt')
    check('app_watch_stop', lambda: call('app_watch_stop', forget=True))
    check('app_permission', lambda: call('app_permission', package=S, permission='android.permission.CAMERA', grant=True))
    check('it is granted', lambda: adb('dumpsys package ' + S + ' | grep CAMERA'), 'granted=true')
    b = check('app_backup', lambda: call('app_backup', package=S), 'hasPrivateData')
    check('app_remove data', lambda: call('app_remove', package=S, what='clear_data'))
    check('it is gone', lambda: adb('ls /data/data/%s/files 2>&1' % S), lambda s: 'om_sample' not in s)
    folder = check('app_backups', lambda: call('app_backups', package=S), S)['backups'][0]['folder']
    check('app_restore', lambda: call('app_restore', folder=folder))
    check('its data is back', lambda: adb('cat /data/data/%s/files/om_sample.txt' % S), 'rebuilt')
    check('app_remove', lambda: call('app_remove', package=S, what='uninstall')); check('it is not there', lambda: str(S in adb('pm list packages')), 'False')
    adb('rm', '-rf', folder)
def many():
    # Several at once, and one that is cancelled halfway.
    out = []; ts = [threading.Thread(target=lambda: out.append(call('file_list', path='/system/bin')['total'])) for _ in range(12)]
    [t.start() for t in ts]; [t.join() for t in ts]; check('12 at once', lambda: str(out), lambda s: len(out) == 12 and len(set(out)) == 1)
    p = subprocess.Popen(['curl', '-sN', URL, '-H', 'Authorization: Bearer full', '-H', 'Content-Type: application/json', '-H', 'Accept: application/json, text/event-stream', '-H', 'MCP-Protocol-Version: 2025-11-25', '-d', json.dumps({'jsonrpc': '2.0', 'id': 9, 'method': 'tools/call', 'params': {'name': 'shell_run', 'arguments': {'command': 'sleep 888'}, '_meta': {'progressToken': 1}}})])
    time.sleep(4); a = adb('pgrep -f "[s]leep 888" | wc -l').strip(); p.kill(); time.sleep(11)
    check('closing the connection stops what it was doing', lambda: a + ' then ' + adb('pgrep -f "[s]leep 888" | wc -l').strip(), lambda s: s != '0 then 0' and s.endswith('then 0'))
def noroot():
    check('without permission for root, a file of the phone', lambda: call('file_list', 'noroot', path=D), 'sample.apk')
    refused('but not one of the system', lambda: call('file_list', 'noroot', path='/data/misc/keystore'), 'root')
    refused('nor the root terminal', lambda: call('shell_run', 'noroot', command='id', root=True), 'root')
    refused('nor what needs it', lambda: call('process_kill', 'noroot', pid=99999))
if sys.argv[1] == 'delete':
    try: print('ANSWER', call('file_delete', 'asks', paths=[sys.argv[2]]))
    except Bad as e: print('REFUSED', e)
    sys.exit()
for part in sys.argv[1:]:
    print('=== ' + part + ' ===')
    try: globals()[part]()
    except Exception as e: print('FAIL ', part, type(e).__name__, e); FAILED.append(part)
sys.exit(bool(FAILED))
