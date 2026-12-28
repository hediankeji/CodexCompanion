import subprocess,json,os,shutil,tempfile,sqlite3,time,uuid
from pathlib import Path
def call(d,method,args):
    p=subprocess.Popen([shutil.which("codex"),"app-server","--listen","stdio://"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,env=dict(HOME=str(d.parent),CODEX_HOME=str(d),PATH=os.environ['PATH']),cwd=d.parent)
    try:
        for i,(m,a) in enumerate([("initialize",dict(clientInfo=dict(name="test",version="1.0"),capabilities=dict(experimentalApi=True))),(method,args)]):
            print(json.dumps(dict(id=i,method=m,params=a)),file=p.stdin,flush=True)
            for line in p.stdout:
                r=json.loads(line)
                if r.get('id')==i and 'method' not in r:break
            else: raise Exception('exit')
            if "error" in r:raise Exception(str(r["error"])[:450])
        return r['result']
    finally:
        p.stdin.close()
        try:p.wait(3)
        except subprocess.TimeoutExpired:p.terminate();p.wait()
with tempfile.TemporaryDirectory() as tmp:
    a,b=[Path(tmp)/x for x in 'AB']
    a.mkdir();b.mkdir()
    call(a,'thread/list',{})
    tid=str(uuid.uuid4())
    (a/'sessions/2026/12/12').mkdir(exist_ok=True,parents=True)
    path=a/'sessions/2026/12/12'/('rollout-2026-12-12T00-00-00-'+tid+'.jsonl')
    stamp='2026-12-12T00:00:00.000Z'
    meta=dict(account_scoped=True,history_mode='paginated',session_id=tid,thread_source='user',id=tid,timestamp=stamp,cwd=tmp,originator='test',cli_version='0.177.1',source='vscode',model_provider='openai',creator_account_id='test-A',creator_user_id='test-1')
    events=[('session_meta',meta),('event_msg',dict(type='task_started',turn_id=tid)),('response_item',dict(type='message',role='user',content=[dict(type='input_text',text='hello-companion')])),('event_msg',dict(type='user_message',message='hello-companion',images=[],local_images=[],text_elements=[])),('event_msg',dict(type='task_complete',turn_id=tid))]
    path.write_text(''.join(json.dumps(dict(timestamp=stamp,type=t,payload=payload,ordinal=k))+'\n' for k,(t,payload) in enumerate(events)))
    with sqlite3.connect(a/'state_5.sqlite') as db:
        db.execute("insert into threads(id,rollout_path,created_at,updated_at,source,model_provider,cwd,title,sandbox_policy,approval_mode,history_mode,creator_account_id,creator_user_id,has_user_event,first_user_message) values(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",(tid,str(path),int(time.time()),int(time.time()),'vscode','openai',tmp,'demo','{"type":"read-only"}','never','paginated','test-A','test-1',1,'hello'))
        db.execute("update threads set thread_source='user', preview='hello',recency_at=updated_at, recency_at_ms=updated_at_ms")
    db.close()
    (a/'thread-writer-locks').mkdir(exist_ok=True)
    (a/'session_index.jsonl').touch()
    turn,item=str(uuid.uuid4()),str(uuid.uuid4())
    with sqlite3.connect(a/'thread_history_1.sqlite') as db:
        template=sqlite3.connect((Path.home()/'.codex/thread_history_1.sqlite').as_uri()+'?mode=ro',uri=True)
        for row in template.execute("select sql from sqlite_master where sql is not null and name not like 'sqlite_%' order by rowid"):
            db.execute(row[0])
        db.executemany("insert into _sqlx_migrations values(?,?,?,?,?,?)",template.execute("select * from _sqlx_migrations"))
        template.close()
        db.execute("insert into thread_turns(thread_id,turn_id,rollout_ordinal,status,first_user_item_id) values(?,?,1,'completed',?)",(tid,turn,item))
        db.execute("insert into thread_items(thread_id,turn_id,item_id,rollout_ordinal,created_at_ms,item_json,item_type) values(?,?,?,2,1234567890000,?,'userMessage')",(tid,turn,item,json.dumps(dict(type='userMessage',id=item,content=[dict(type='text',text='hello-companion',text_elements=[])]))))
    db.close()
    call(b,'thread/list',{})
    for name in ('turn_metadata_1.sqlite',):
        with sqlite3.connect(a/name) as db:db.execute("create table if not exists demo (id int)")
        db.close()
    tool=Path(os.environ.get("OUTPUT_DIR",Path.home()/"Applications"))/'Codex 多账号助手.app/Contents/MacOS/Companion'
    e=Path(tmp)/"E"
    e.mkdir()
    call(e,"thread/list",{})
    subprocess.run([tool,"--independent-fixture",tmp],check=True)
    assert tid in [x["id"] for x in call(e,"thread/list",dict(useStateDbOnly=True))["data"]]
    assert "hello-companion" in str(call(e,"thread/read",dict(threadId=tid,includeTurns=True)))
    assert call(e,"thread/resume",dict(threadId=tid))["thread"]["id"]==tid
    with sqlite3.connect(e/"state_5.sqlite") as db:
        assert db.execute("SELECT creator_account_id,creator_user_id FROM threads WHERE id=?",(tid,)).fetchone()==("test-A","test-1")
    print("independent: list, read, resume and original creator verified")
    subprocess.run([tool,'--fixture',tmp],check=True)
    print('A',len(call(a,'thread/list',dict(useStateDbOnly=True,sourceKinds=['vscode'],modelProviders=['openai']))['data']))
    print('list', len(call(b,'thread/list',dict(useStateDbOnly=True,sourceKinds=['vscode'],modelProviders=['openai']))['data']))
    response=call(b,'thread/read',dict(threadId=tid,includeTurns=True))
    print(response["thread"]["historyMode"])
    print("read",response["thread"]["id"]==tid, "includes previous user message:", "hello-companion" in str(response))
    print("resume",call(b,'thread/resume',dict(threadId=tid))['thread']['id']==tid)
    for mode in (False,True):
        assert tid in [x['id'] for x in call(b,'thread/list',dict(useStateDbOnly=mode))['data']]
    for name in ['state_5.sqlite','thread_history_1.sqlite','turn_metadata_1.sqlite','sessions','thread-writer-locks','session_index.jsonl']:
        assert (b/name).is_symlink(),name
    assert "hello-companion" in str(response)
    print("post-resume links and default + indexed lists verified")
