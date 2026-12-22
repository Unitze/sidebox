const fs=require("node:fs"),path=require("node:path"),os=require("node:os")
const dir=path.join(os.homedir(),"Library/Application Support/Sidebox")
const mode=process.argv[2]
function store(id,primary,secondary){
  if(!Number.isFinite(primary?.usedPercent) && !Number.isFinite(secondary?.usedPercent))return
  const quota={id,used:primary?.usedPercent,week:secondary?.usedPercent,reset:primary?.resetsAt,weeklyReset:secondary?.resetsAt,time:Date.now()/1000}
  fs.mkdirSync(dir,{recursive:true,mode:0o700})
  const file=path.join(dir,id+".quota")
  fs.writeFileSync(file+"."+process.pid+".tmp",JSON.stringify(quota),{mode:0o600});fs.renameSync(file+"."+process.pid+".tmp",file)
}
if(mode==="claude" || mode==="claude-summary"){
  const raw=fs.readFileSync(0,"utf8")
  if(mode==="claude") process.stdout.write(raw)
  try {
    const limits=JSON.parse(raw).rate_limits
    const value=x=>({usedPercent:x?.used_percentage,resetsAt:x?.resets_at})
    const primary=value(limits?.five_hour), secondary=value(limits?.seven_day)
    store("Claude",primary,secondary)
    if(mode==="claude-summary"){
      const remaining=v=>Number.isFinite(v.usedPercent) ? Math.round(100-v.usedPercent)+"%" : "—"
      process.stdout.write("Claude · 5h "+remaining(primary)+" · 7d "+remaining(secondary)+" remaining")
    }
  } catch { /* A missing status update must not break an existing status line. */ }
}else if(mode==="codex"){
  const child=require("node:child_process").spawn(process.argv[3],["app-server"],{stdio:["pipe","pipe","ignore"]})
  const send=o=>child.stdin.write(JSON.stringify(o)+"\n")
  const stop=()=>{child.stdin.end();child.kill();process.exit()}
  setTimeout(stop,12000)
  child.on("error",stop)
  child.on("exit",()=>process.exit())
  child.stdin.on("error",stop)
  require("node:readline").createInterface({input:child.stdout}).on("line",line=>{
    let msg
    try{msg=JSON.parse(line)}catch{return}
    if(msg.id===1){
      send({method:"initialized"})
      send({method:"account/rateLimits/read",id:2,params:null})
    }
    if(msg.id===2){
      const r=msg.result?.rateLimits
      store("Codex",r?.primary,r?.secondary)
      stop()
    }
  })
  send({method:"initialize",id:1,params:{clientInfo:{name:"sidebox",title:"Sidebox",version:"1.0.0"}}})
}
