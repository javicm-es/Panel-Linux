typealias LocalState<T> = SwiftUI.State<T>
import SwiftUI
import Security

func key(_ host:String)->[String:Any] {
 [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"es.javicm.PanelLinux.sudo",kSecAttrAccount as String:host]
}
func saved(_ host:String)->String? {
 var q=key(host), v:CFTypeRef?
 q[kSecReturnData as String]=true
 guard SecItemCopyMatching(q as CFDictionary,&v)==0, let d=v as? Data else{return nil}
 return String(data:d,encoding:.utf8)
}
func save(_ host:String,_ password:String)->OSStatus {
 var q=key(host)
 let a=[kSecValueData as String:Data(password.utf8)]
 let s=SecItemUpdate(q as CFDictionary,a as CFDictionary)
 if s != errSecItemNotFound{return s}
 q.merge(a){_,b in b}
 return SecItemAdd(q as CFDictionary,nil)
}
func ssh(_ host:String,_ command:String,_ password:String="")->(Int32,String){
 let p=Process(), input=Pipe(), out=Pipe()
 p.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
 p.arguments=["-T","-oBatchMode=yes","-oPreferredAuthentications=publickey","-oStrictHostKeyChecking=yes","-oConnectTimeout=6","-oServerAliveInterval=10","-oServerAliveCountMax=3",host,command]
 p.standardInput=input;p.standardOutput=out;p.standardError=out
 do{try p.run()}catch{return (255,error.localizedDescription)}
 if !password.isEmpty{try? input.fileHandleForWriting.write(contentsOf:Data((password+"\n").utf8))}
 try? input.fileHandleForWriting.close()
 let data=out.fileHandleForReading.readDataToEndOfFile()
 p.waitUntilExit()
 return (p.terminationStatus,String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))
}
let unit="puesta-al-dia.service"

let vmQuery="LC_ALL=C /usr/bin/virsh -c qemu:///system domstate win11-eng"
let vmStart="state=$(\(vmQuery)) && [ \"$state\" = 'shut off' ] && /usr/bin/virsh -c qemu:///system start win11-eng"
let rebootCheck="state=$(systemctl is-active puesta-al-dia.service); case \"$state\" in inactive|failed) : ;; *) echo 'Acción bloqueada por el estado de la actualización'; exit 43 ;; esac; "
let powerPrefix="if tmux has-session -t panel-version 2>/dev/null; then echo Versión en curso; exit 44; fi; "+rebootCheck+"sudo -k -S -p '' -- /usr/bin/systemctl --no-block "
struct Machine:View {
 @Environment(\.colorScheme) var scheme
 enum HostAction:String, Identifiable {
 case shutdown="Apagar", restart="Reiniciar"
 var id:String{rawValue}
 }
 @LocalState var hostAction:HostAction?=nil
 var restartDialog:Bool{hostAction != nil}
 @LocalState var guests=""
 @LocalState var stopping=false
 @LocalState var distDialog=false
 @LocalState var release=""
 @LocalState var candidate=""
 @LocalState var checking=false
 func checkRelease(){
 guard available else{return}
 checking=true; candidate="";release="Consultando versiones…"
 let target=host, fed=os=="fedora"
 let query=guardOS+(fed ? """
 python3 - <<'PYTHON'
import json,urllib.request,platform,re
with urllib.request.urlopen("https://fedoraproject.org/releases.json",timeout=20) as f:
 versions=[int(x["version"]) for x in json.load(f) if x["arch"]==platform.machine() and re.fullmatch("[0-9]+",x["version"])]
current=int(platform.freedesktop_os_release()["VERSION_ID"])
if current+1 in versions: print("NEXT",current+1)
elif current in versions: print("CURRENT")
else: print("UNKNOWN")
PYTHON
""" : "LC_ALL=C timeout 60 do-release-upgrade -c")
 DispatchQueue.global().async{
 let (rc,msg)=ssh(target,query)
 DispatchQueue.main.async{
 checking=false;log=msg
 if fed && rc==0 && msg.hasPrefix("NEXT "),let n=Int(msg.dropFirst(5)){candidate=String(n);release="Fedora "+candidate+" disponible"}
 else if fed && rc==0 && msg=="CURRENT"{release="Fedora al día"}
 else if !fed && rc==0 && msg.contains("New release") && msg.contains("available"){candidate="Ubuntu";release="Nueva versión de Ubuntu disponible"}
 else if !fed && (msg.contains("No new release found") || msg.contains("There is no development version of an LTS available")) && !msg.contains("Failed to connect"){release="Sin nueva versión disponible según Ubuntu"}
 else{release="Consulta fallida · Ver detalles"}
 }
 }
 }
 func launchUpgrade(){
 guard available && !candidate.isEmpty else{return}
 let fed=os=="fedora"
 if fed && Int(candidate)==nil{return}
 let task=fed ? "sudo dnf upgrade --refresh && sudo dnf system-upgrade download --releasever=\(candidate) && read -r -p '¿Reiniciar e instalar Fedora \(candidate)? Escribe SI: ' answer && [ \"$answer\" = SI ] && sudo dnf system-upgrade reboot" : "sudo do-release-upgrade"
 let install=fed ? "sudo dnf install tmux" : "sudo apt-get install tmux"
 func quote(_ str:String)->String{"'"+str.replacingOccurrences(of:"'",with:"'\\''")+"'"}
 let remote=guardOS+rebootCheck+"if ! command -v tmux >/dev/null; then "+install+" || exit 1; fi; exec tmux new-session -A -s panel-version "+quote("bash -c "+quote(task))
 let script="#!/bin/bash\nrm -f -- \"$0\"\n/usr/bin/ssh -tt -o StrictHostKeyChecking=yes "+host+" "+quote(remote)+"\necho 'Sesión terminada. Para reconectar: ssh -t "+host+" tmux attach -t panel-version'\nread -r -p 'Pulsa Intro para cerrar'\n"
 let file=FileManager.default.temporaryDirectory.appendingPathComponent("Panel-"+UUID().uuidString+".command")
 do{
 try Data(script.utf8).write(to:file,options:.withoutOverwriting)
 try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:file.path)
 if !NSWorkspace.shared.open(file){result="No se pudo abrir Terminal"}
 }catch{result=error.localizedDescription}
 }
 @LocalState var vm=""
 @LocalState var rebooting=false
 @LocalState var beforeBoot=""
 @LocalState var boot=""
 @LocalState var startDialog=false
 @LocalState var powerDialog=false
 @LocalState var powerOff=false
 func changeVM(_ shutdown:Bool){
 guard name=="LP760", available, vm=="running" else{return}
 let op=shutdown ? "shutdown" : "reboot"
 let target=host
 let command=guardOS+"state=$(\(vmQuery)) || exit 1; if [ \"$state\" != running ]; then echo 'win11-eng no está encendida'; exit 2; fi; /usr/bin/virsh -c qemu:///system \(op) win11-eng"
 busy=true
 result="Enviando orden a win11-eng…"
 DispatchQueue.global().async{
 let (rc,msg)=ssh(target,command)
 DispatchQueue.main.async{
 busy=false;log=msg
 result=rc==0 ? (shutdown ? "Apagado solicitado a win11-eng" : "Reinicio solicitado a win11-eng") : "Error en win11-eng · Ver detalles"
 run()
 if rc==0{
 for delay in [5,15]{
 DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)){
 if !dialog && !restartDialog && !powerDialog && !startDialog && !distDialog{run()}
 }
 }
 }
 }
 }
 }
 var available:Bool{!checking && online && !busy && !stopping && !rebooting && !status.hasPrefix("Actualizando")}
 func action(_ restart:Bool,_ secret:String="",shutdown:Bool=false){
 guard !shutdown || (restart && name=="LP760" && host=="lp760-ts" && os=="ubuntu") else{return}
 guard available else{return}
 busy=true
 let target=host, cmd=guardOS+(restart ? powerPrefix+(shutdown ? "poweroff" : "reboot") : vmStart)
 result=shutdown ? "Solicitando apagado…" : restart ? "Solicitando reinicio…" : "Arrancando win11-eng…"
 DispatchQueue.global().async{
 let (rc,msg)=ssh(target,cmd,secret)
 DispatchQueue.main.async{
 busy=false; log=msg
 if shutdown && (rc==0 || rc==255){
 stopping=true;beforeBoot=boot
 result=rc==0 ? "Apagado solicitado a LP760" : "Conexión perdida · Apagado sin confirmar"
 DispatchQueue.main.asyncAfter(deadline:.now()+90){
 if stopping{stopping=false;result="No se ha podido confirmar el apagado"}
 }
 }else if restart && (rc==0 || rc==255){
 rebooting=true;beforeBoot=boot
 result="Esperando a que vuelva el equipo…"
 DispatchQueue.main.asyncAfter(deadline:.now()+180){
 if rebooting{rebooting=false;result="No se ha podido confirmar el reinicio"}
 }
 }else{result=rc==0 ? "Arranque solicitado" : "No se pudo completar · Ver detalles"}
 run()
 }
 }
 }

 let name:String, os:String
 var host:String{name.lowercased()+"-ts"}
 var packages:String{os=="fedora" ? "/usr/bin/dnf -y --refresh upgrade" : "export DEBIAN_FRONTEND=noninteractive; /usr/bin/apt-get -o APT::Update::Error-Mode=any update && /usr/bin/apt-get -y --no-remove -o Dpkg::Options::=--force-confold upgrade"}
 var guardOS:String{" . /etc/os-release && [ \"$ID\" = \(os) ] && [ \"$(hostname -s)\" = \(name.lowercased()) ] || exit 42; "}
 @LocalState var online=false; @LocalState var busy=false; @LocalState var updating=false; @LocalState var dialog=false; @LocalState var remember=false; @LocalState var details=false
 @LocalState var status="Comprobando…"; @LocalState var version=""; @LocalState var log=""; @LocalState var password=""; @LocalState var result=""; @LocalState var stamp=""
 func run(_ update:Bool=false){
 guard !checking && !busy && !updating else{return}
 busy=true
 let secret=password, keep=remember, target=host
 password=""
 let command=guardOS+(update ? "if tmux has-session -t panel-version 2>/dev/null; then echo Versión en curso; exit 44; fi; sudo -k -S -p '' -- /usr/bin/systemd-run --unit=\(unit) --collect --wait /bin/sh -ec '\(packages)'; rc=$?; if [ $rc -eq 0 ]; then echo PANEL_OK; fi; exit $rc" : "echo \"$PRETTY_NAME\"; systemctl is-active \(unit) || :; if test -f /run/reboot-required; then echo Reinicio pendiente; fi; echo boot=$(cat /proc/sys/kernel/random/boot_id)"+(os=="ubuntu" ? "; echo vm=$(\(vmQuery) 2>/dev/null); echo guests=$( /usr/bin/virsh -c qemu:///system list --name 2>/dev/null || echo desconocido )" : ""))
 if update{updating=true;result="Instalando actualizaciones…";log=""}
 DispatchQueue.global().async{
 let (rc,msg)=ssh(target,command,secret)
 DispatchQueue.main.async{
 busy=false
 stamp=Date().formatted(date:.omitted,time:.standard)
 if update{
 updating=false
 log=msg
 if rc==0 && msg.components(separatedBy:"\n").contains("PANEL_OK"){
 result="Actualización completada"
 if keep && save(target,secret) != 0{result+=" · Error al guardar en el Llavero"}
 }else{result=rc==255 ? "Conexión perdida · Comprueba el estado" : "No se pudo completar · Ver detalles"}
 run()
 }else{
 online=rc==0
 let lines=msg.components(separatedBy:"\n")
 vm=String((lines.first{$0.hasPrefix("vm=")} ?? "").dropFirst(3))
 guests=String((lines.first{$0.hasPrefix("guests=")} ?? "guests=desconocido").dropFirst(7))
 if stopping && !online{stopping=false;result="SSH desconectado tras solicitar apagado"}
 boot=String((lines.first{$0.hasPrefix("boot=")} ?? "").dropFirst(5))
 if rebooting && online && !boot.isEmpty && !beforeBoot.isEmpty && boot != beforeBoot{rebooting=false;result="Reinicio confirmado";log=""}
 version=online ? lines.first ?? "" : ""
 status=online ? (lines.contains("active") || lines.contains("activating") ? "Actualizando" : "SSH disponible") : (rc==42 ? "Equipo inesperado" : "SSH inaccesible")
 if lines.contains("Reinicio pendiente"){status+=" · Reinicio pendiente"}
 if !online{log=msg;candidate="";release=""}
 }
 }
 }
 }
 var body:some View{
 VStack(alignment:.leading,spacing:12){
 HStack{
 Image(systemName:os=="fedora" ? "laptopcomputer" : "desktopcomputer").font(.largeTitle).foregroundStyle(Color.accentColor)
 VStack(alignment:.leading){Text(name).font(.title2.bold());Text(version.isEmpty ? host : version).foregroundStyle(.secondary)}
 Spacer()
 Button("Reiniciar…"){password=saved(host) ?? "";restartDialog=true}.disabled(!available)
 Button("Actualizar…"){password=saved(host) ?? "";remember = !password.isEmpty;dialog=true}.buttonStyle(.borderedProminent).disabled(!available)
 if name=="LP760"{
 Button("Apagar"){password=saved(host) ?? "";hostAction = .shutdown}.disabled(!available)
 }
 Button{run()}label:{Image(systemName:"arrow.clockwise")}.disabled(busy).help("Comprobar SSH")
 }
 HStack{Circle().fill(online ? Color.green : .orange).frame(width:9,height:9);Text(updating ? "Actualizando" : status);Spacer();Text(stamp).monospacedDigit().foregroundStyle(.secondary)}
 if os=="ubuntu"{
 Divider()
 HStack{
 Image(systemName:"square.stack.3d.up")
 Text("win11-eng").bold()
 Text(vm=="running" ? "Encendida" : vm=="shut off" ? "Apagada" : vm.isEmpty ? "Sin datos" : vm).foregroundStyle(vm=="running" ? Color.green : Color.secondary)
 Spacer()
 Menu("Acciones"){
 Button("Reiniciar win11-eng…"){powerOff=false;powerDialog=true}.disabled(vm != "running")
 Button("Apagar win11-eng…"){powerOff=true;powerDialog=true}.disabled(vm != "running")
 }.fixedSize().disabled(!available).help("Reiniciar o apagar win11-eng cuando esté encendida")
 Button("Encender…"){startDialog=true}.disabled(vm != "shut off" || !available)
 }
 }
 Divider()
 HStack{
 Button("Comprobar versión"){checkRelease()}.disabled(!available)
 Text(release.isEmpty ? "Distribución" : release).font(.callout).foregroundStyle(.secondary)
 Spacer()
 if !candidate.isEmpty{Button("Actualizar distribución…"){distDialog=true}.disabled(!available)}
 }
 if updating{ProgressView().progressViewStyle(.linear)}
 HStack{Text(result);Spacer();if !log.isEmpty{Button("Detalles"){details=true}}}
 }.padding(18).background(scheme == .dark ? Color(white:0.095) : Color.white,in:RoundedRectangle(cornerRadius:16))
 .sheet(item:$hostAction,onDismiss:{password=""}){ selected in
 let shutdownHost = selected == .shutdown
 VStack(alignment:.leading,spacing:15){
 Text("¿"+selected.rawValue+" "+name+"?").font(.title2.bold())
 Text("Se interrumpirán las sesiones y los servicios de "+name+".")
 if shutdownHost{Text("Para volver a encender LP760 necesitarás acceso físico o Wake-on-LAN.")}
 if os=="ubuntu" && !guests.isEmpty && guests != "desconocido"{Text("Máquinas virtuales activas en la última comprobación: "+guests).foregroundStyle(.orange)}
 if os=="ubuntu"{Text("También se interrumpirán las máquinas virtuales activas de LP760.").foregroundStyle(.orange)}
 SecureField("sudo · "+name,text:$password)
 HStack{Button("Cancelar"){hostAction=nil}.keyboardShortcut(.cancelAction);Spacer()
 Button(selected.rawValue+" "+name,role:.destructive){let secret=password;hostAction=nil;action(true,secret,shutdown:shutdownHost)}.disabled(password.isEmpty || !available)}
 }.padding(24).frame(width:430)
 }
 .alert("¿Actualizar la distribución en "+name+"?",isPresented:$distDialog){
 Button("Cancelar",role:.cancel){}
 Button("Abrir Terminal"){launchUpgrade()}
 }message:{Text("Haz una copia de seguridad y asegúrate de tener acceso local. El asistente puede instalar tmux, cambiar paquetes y pedir un reinicio. Para recuperar la sesión usa tmux attach -t panel-version.")}
 .alert(powerOff ? "¿Apagar win11-eng?" : "¿Reiniciar win11-eng?",isPresented:$powerDialog){
 Button("Cancelar",role:.cancel){}
 Button(powerOff ? "Apagar win11-eng" : "Reiniciar win11-eng",role:.destructive){changeVM(powerOff)}.disabled(!available || vm != "running")
 }message:{Text("Guarda el trabajo abierto en Windows. LP760 seguirá encendido. Si Windows no responde, la app no forzará el cierre.")}
 .alert("¿Encender win11-eng en LP760?",isPresented:$startDialog){
 Button("Cancelar",role:.cancel){}
 Button("Encender"){action(false)}
 }
 .onAppear{run()}.onReceive(Timer.publish(every:30,on:.main,in:.common).autoconnect()){_ in if !dialog && !restartDialog && !distDialog && !powerDialog && !startDialog{run()}}
 .sheet(isPresented:$dialog){
 VStack(alignment:.leading,spacing:16){
 Text("Actualizar "+name).font(.title.bold())
 Text("Se instalarán los paquetes disponibles. Algunos servicios podrían reiniciarse. El equipo no se reiniciará automáticamente.")
 Text(packages).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
 SecureField("Contraseña de sudo",text:$password)
 Toggle("Guardar en el Llavero de este Mac",isOn:$remember)
 HStack{Button("Cancelar"){password="";dialog=false}.keyboardShortcut(.cancelAction);Spacer();Button("Instalar"){dialog=false;run(true)}.disabled(password.isEmpty || busy || !online).keyboardShortcut(.defaultAction)}
 }.padding(24).frame(width:450)
 }
 .sheet(isPresented:$details){VStack{ScrollView{Text(log+"\n\nRegistro remoto en "+host+"\nsudo journalctl -u "+unit+" -n 100").font(.system(.body,design:.monospaced)).textSelection(.enabled)};Button("Cerrar"){details=false}.keyboardShortcut(.cancelAction)}.padding().frame(width:520,height:320)}
 }
}

struct Dashboard:View{
 @Environment(\.colorScheme) var scheme
 var body:some View{
 VStack(alignment:.leading,spacing:16){
 Text("Mis equipos").font(.largeTitle.bold())
 Text("Tailscale  ·  Comprobación SSH cada 30 segundos").foregroundStyle(.secondary)
 Machine(name:"LP460",os:"fedora")
 Machine(name:"LP760",os:"ubuntu")
 }.padding(24).frame(width:625).background((scheme == .dark ? Color.black : Color(nsColor:.windowBackgroundColor)).ignoresSafeArea())
 .onAppear{NSApp.activate(ignoringOtherApps:true)}
 }
}
@main struct Panel:App{
 var body:some Scene{Window("Panel Linux",id:"main"){Dashboard()}.windowResizability(.contentSize)}
}
