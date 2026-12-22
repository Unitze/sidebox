const fs=require("node:fs"),os=require("node:os"),path=require("node:path")
const root=path.join(os.homedir(),"Library/Application Support/Sidebox")
fs.mkdirSync(root,{recursive:true,mode:0o700})
const [bundle,app]=process.argv.slice(2)
const uid=require("node:crypto").randomUUID()
const file=path.join(root,uid+".feed")
function post(msg){
  const b=Buffer.from(JSON.stringify(msg)),header=Buffer.alloc(4)
  header.writeUInt32LE(b.length);process.stdout.write(Buffer.concat([header,b]))
}
let buffer=Buffer.alloc(0)
process.stdin.on("data",chunk=>{
  buffer=Buffer.concat([buffer,chunk])
  while(buffer.length>=4){
    const n=buffer.readUInt32LE()
    if(n>8388608)process.exit(1)
    if(buffer.length<n+4)return
    const data=JSON.parse(buffer.subarray(4,n+4));buffer=buffer.subarray(n+4)
    const key=id=>"ext:"+uid+":"+id
    const tabs=data.tabs.map(t=>({bundle,app,title:t.title||t.address,kind:"tab",address:t.address,active:t.active,token:key(t.id)}))
    const media=data.media.map(t=>({...t,id:key(t.tab),name:app,priority:1}))
    fs.writeFileSync(file+".tmp",JSON.stringify({time:Date.now()/1000,tabs,media,quotas:data.quotas}),{mode:0o600})
    fs.renameSync(file+".tmp",file)
  }
})
post({ready:true})
setInterval(()=>{
  for(const f of fs.readdirSync(root).filter(f=>f.startsWith(uid+"-")&&f.endsWith(".cmd"))){
    const p=path.join(root,f)
    try{post(JSON.parse(fs.readFileSync(p,"utf8")));fs.unlinkSync(p)}catch{}
  }
},200)
process.stdin.on("end",()=>process.exit())
process.on("exit",()=>{if(fs.existsSync(file))fs.unlinkSync(file)})
