// Run only from Sidebox's Claude Code settings. Never execute the user's existing command.
const fs = require("node:fs")
const path = require("node:path")
const os = require("node:os")
const {randomUUID} = require("node:crypto")
const dir = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), ".claude")
const file = path.join(dir, "settings.json")
const mode = process.argv[2]
const quote = text => "'" + text.replaceAll("'", "'\\''") + "'"
const command = quote(process.execPath)+" "+quote(path.join(__dirname,"usage.cjs"))
const prefix = command+" claude | (\n"
const standalone = command+" claude-summary"
function run() {
  if (fs.existsSync(file) && !fs.lstatSync(file).isFile()) throw Error()
  const raw = fs.existsSync(file) ? fs.readFileSync(file,"utf8") : null
  const settings = JSON.parse(raw ?? "{}")
  if(!settings || typeof settings !== "object" || Array.isArray(settings)) throw Error()
  const line=settings.statusLine
  const current=line?.command ?? ""
  const wrapped=current.startsWith(prefix) && current.endsWith("\n)")
  const linked=wrapped || current===standalone
  if(mode==="status") return linked ? "linked" : "off"
  if(mode==="connect") {
    if(linked) return "linked"
    if(line && (line.type!=="command" || !current || current.includes("usage.cjs"))) throw Error()
    if(line) line.command=prefix+current+"\n)"
    else settings.statusLine={type:"command",command:standalone}
  } else if(mode==="disconnect" && linked) {
    if(wrapped) line.command=current.slice(prefix.length,-2)
    else delete settings.statusLine
  } else throw Error()
  fs.mkdirSync(dir,{recursive:true,mode:0o700})
  const tmp=file+"."+randomUUID()
  fs.writeFileSync(tmp,JSON.stringify(settings,null,2)+"\n",{flag:"wx",mode:0o600})
  try {
    if((fs.existsSync(file) ? fs.readFileSync(file,"utf8") : null)!==raw) throw Error()
    fs.renameSync(tmp,file)
  } finally {if(fs.existsSync(tmp)) fs.unlinkSync(tmp)}
  return mode==="connect" ? "linked" : "off"
}
try {process.stdout.write(run())} catch {process.stdout.write("error");process.exitCode=1}
