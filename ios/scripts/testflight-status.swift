// Prints the newest TestFlight builds and waits up to 4 minutes while the newest is processing (ADR-046). Read-only.
//   bash ios/scripts/testflight-status.sh
import Foundation
import CryptoKit
let a=CommandLine.arguments
func b(_ d:Data)->String{d.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")}
let key=try P256.Signing.PrivateKey(pemRepresentation:String(contentsOfFile:a[1],encoding:.utf8))
let id=URL(fileURLWithPath:a[1]).deletingPathExtension().lastPathComponent.replacingOccurrences(of:"AuthKey_",with:"")
func get(_ p:String)->[String:Any]{
 let n=Int(Date().timeIntervalSince1970)
 let h=b(Data("{\"alg\":\"ES256\",\"kid\":\"\(id)\",\"typ\":\"JWT\"}".utf8)),c=b(Data("{\"iss\":\"\(a[2])\",\"iat\":\(n),\"exp\":\(n+600),\"aud\":\"appstoreconnect-v1\"}".utf8))
 let s=b(try! key.signature(for:Data("\(h).\(c)".utf8)).rawRepresentation)
 var r=URLRequest(url:URL(string:"https://api.appstoreconnect.apple.com/v1/"+p)!);r.setValue("Bearer \(h).\(c).\(s)",forHTTPHeaderField:"Authorization")
 var o:[String:Any]=[:];let g=DispatchSemaphore(value:0)
 URLSession.shared.dataTask(with:r){d,x,e in if let d{o=(try? JSONSerialization.jsonObject(with:d)) as? [String:Any] ?? [:]};if let e{print(e.localizedDescription)};g.signal()}.resume();g.wait();return o}
let apps=get("apps?filter%5BbundleId%5D=com.khaled.widgetstudio")
guard let app=(apps["data"] as? [[String:Any]])?.first?["id"] as? String else{print("no app",apps["errors"] ?? "");exit(1)}
for _ in 0..<12 {
 let r=get("builds?filter%5Bapp%5D=\(app)&sort=-uploadedDate&limit=3&include=buildBetaDetail")
 if let e=r["errors"]{print(e)}
 var st=""
 for x in r["data"] as? [[String:Any]] ?? []{let t=x["attributes"] as! [String:Any];let v="\(t["version"]!)";print(v,t["processingState"]!,t["uploadedDate"]!,"encryption:",t["usesNonExemptEncryption"] ?? "nil");if st.isEmpty{st="\(t["processingState"]!)"}}
 for x in r["included"] as? [[String:Any]] ?? []{let t=x["attributes"] as! [String:Any];print("  internal:",t["internalBuildState"] ?? "","external:",t["externalBuildState"] ?? "")}
 print("app",app,Date()); if !st.isEmpty && st != "PROCESSING"{break}
 fflush(stdout);sleep(20)}
