// CadAsk SIWC native helpers. .NET Framework 4.7 / Windows PowerShell 5.1.
// No startup I/O, browser launch, environment credentials, or model requests.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;

namespace CadAsk.Siwc0313 {
    public sealed class AuthFailure : Exception {
        public AuthFailure(string code) : base(code) { }
    }
    public sealed class Identity {
        public string Subject { get; internal set; }
        public string Email { get; internal set; }
        public string Name { get; internal set; }
    }
    public sealed class HttpReply {
        public int StatusCode { get; internal set; }
        public string Body { get; internal set; }
        public override string ToString() { return "SIWC HTTP reply (private)"; }
    }
    public static class Native {
        internal static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        static readonly byte[] Entropy = Encoding.ASCII.GetBytes("CadAsk/SIWC/CurrentUser/v1");
        static readonly byte[] Magic = Encoding.ASCII.GetBytes("CADCHAT1");
        public static long Now() { return (long)(DateTime.UtcNow - new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc)).TotalSeconds; }
        public static string RandomValue() {
            byte[] b = new byte[32]; using (var r = RandomNumberGenerator.Create()) r.GetBytes(b);
            return B64(b);
        }
        public static string B64(byte[] b) { return Convert.ToBase64String(b).TrimEnd('=').Replace('+','-').Replace('/','_'); }
        public static byte[] UnB64(string s) {
            if (String.IsNullOrEmpty(s) || s.Length > 131072 || s.Length % 4 == 1) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
            for (int i=0;i<s.Length;i++) if (!(Char.IsLetterOrDigit(s[i]) && s[i] < 128) && s[i]!='-' && s[i]!='_') throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
            try { return Convert.FromBase64String(s.Replace('-','+').Replace('_','/') + new string('=', (4-s.Length%4)%4)); }
            catch { throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); }
        }
        public static string Challenge(string verifier) { using (var h=SHA256.Create()) return B64(h.ComputeHash(Encoding.ASCII.GetBytes(verifier))); }
        public static bool Equal(string a, string b) {
            if (a==null || b==null) return false;
            byte[] x=Utf8.GetBytes(a), y=Utf8.GetBytes(b);
            int d=x.Length ^ y.Length, n=Math.Max(x.Length,y.Length);
            for (int i=0;i<n;i++) d |= (i<x.Length?x[i]:0) ^ (i<y.Length?y[i]:0);
            return d==0;
        }
        public static void RequireAuthUri(string value) {
            Uri u;
            if (!Uri.TryCreate(value,UriKind.Absolute,out u) || u.Scheme!="https" || u.Host!="auth.openai.com" || u.Port!=443 || u.UserInfo!="" || u.Fragment!="") throw new AuthFailure("CHATGPT_AUTH_CONFIGURATION");
        }
        public static HttpReply Http(string method,string uri,string form,int seconds) {
            RequireAuthUri(uri);
            if (method!="GET" && method!="POST") throw new AuthFailure("CHATGPT_AUTH_CONFIGURATION");
            HttpWebRequest request=null;
            try {
                request=(HttpWebRequest)WebRequest.Create(uri);
                request.Method=method; request.AllowAutoRedirect=false; request.UseDefaultCredentials=false;
                request.Credentials=null; request.Timeout=Math.Min(20000,Math.Max(1000,seconds*1000));
                request.ReadWriteTimeout=request.Timeout; request.KeepAlive=false; request.Accept="application/json";
                request.UserAgent="CadAsk/0.3.13";
                if (method=="POST") {
                    byte[] body=Utf8.GetBytes(form??"");
                    request.ContentType="application/x-www-form-urlencoded"; request.ContentLength=body.Length;
                    try { using (Stream s=request.GetRequestStream()) s.Write(body,0,body.Length); }
                    finally { Array.Clear(body,0,body.Length); }
                }
                HttpWebResponse response;
                try { response=(HttpWebResponse)request.GetResponse(); }
                catch (WebException ex) {
                    response=ex.Response as HttpWebResponse;
                    if (response==null) throw new AuthFailure("CHATGPT_AUTH_TEMPORARY");
                }
                using (response) {
                    if (response.ContentLength > 1048576) throw new AuthFailure("CHATGPT_AUTH_RESPONSE_INVALID");
                    using (Stream s=response.GetResponseStream()) using (var m=new MemoryStream()) {
                        byte[] block=new byte[8192]; int count;
                        while ((count=s.Read(block,0,block.Length))>0) {
                            if (m.Length+count>1048576) throw new AuthFailure("CHATGPT_AUTH_RESPONSE_INVALID");
                            m.Write(block,0,count);
                        }
                        return new HttpReply { StatusCode=(int)response.StatusCode, Body=Utf8.GetString(m.ToArray()) };
                    }
                }
            } catch (AuthFailure) { throw; }
            catch { throw new AuthFailure("CHATGPT_AUTH_TEMPORARY"); }
            finally { if (request!=null) request.Abort(); }
        }
        internal static string FullRoot(string root) {
            try {
                if (Environment.OSVersion.Platform!=PlatformID.Win32NT) throw new AuthFailure("CHATGPT_WINDOWS_REQUIRED");
                string p=Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
                if (p.StartsWith(@"\\",StringComparison.Ordinal) || p.Length<4 || p==Path.GetPathRoot(p).TrimEnd('\\')) throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID");
                GuardPath(p); return p;
            } catch (AuthFailure) { throw; }
            catch { throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID"); }
        }
        internal static void GuardPath(string p) {
            for (string s=p; !String.IsNullOrEmpty(s); s=Path.GetDirectoryName(s)) {
                if ((File.Exists(s)||Directory.Exists(s)) && (File.GetAttributes(s)&FileAttributes.ReparsePoint)!=0) throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID");
                if (s==Path.GetPathRoot(s)) break;
            }
        }
        static void PrivateDirectory(string p) {
            var acl=new DirectorySecurity(); acl.SetAccessRuleProtection(true,false);
            SecurityIdentifier sid=WindowsIdentity.GetCurrent().User; acl.SetOwner(sid);
            acl.AddAccessRule(new FileSystemAccessRule(sid,FileSystemRights.FullControl,InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
            acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid,null),FileSystemRights.FullControl,InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
            new DirectoryInfo(p).SetAccessControl(acl);
        }
        static void PrivateFile(string p) {
            var acl=new FileSecurity(); acl.SetAccessRuleProtection(true,false);
            SecurityIdentifier sid=WindowsIdentity.GetCurrent().User; acl.SetOwner(sid);
            acl.AddAccessRule(new FileSystemAccessRule(sid,FileSystemRights.FullControl,AccessControlType.Allow));
            acl.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid,null),FileSystemRights.FullControl,AccessControlType.Allow));
            new FileInfo(p).SetAccessControl(acl);
        }
        public static StoreLease Acquire(string root) { return new StoreLease(FullRoot(root)); }
        internal static string ReadStore(string root) {
            string p=Path.Combine(root,"accounts.dpapi"); GuardPath(p);
            if (!File.Exists(p)) return null;
            byte[] all=null,encrypted=null,plain=null;
            try {
                if (new FileInfo(p).Length>8388608) throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID");
                all=File.ReadAllBytes(p);
                if (all.Length<=Magic.Length) throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID");
                for(int i=0;i<Magic.Length;i++) if(all[i]!=Magic[i]) throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID");
                encrypted=new byte[all.Length-Magic.Length]; Buffer.BlockCopy(all,Magic.Length,encrypted,0,encrypted.Length);
                plain=ProtectedData.Unprotect(encrypted,Entropy,DataProtectionScope.CurrentUser);
                return Utf8.GetString(plain);
            } catch(AuthFailure) { throw; }
            catch { throw new AuthFailure("CHATGPT_AUTH_STORAGE_UNAVAILABLE"); }
            finally {
                if(plain!=null) Array.Clear(plain,0,plain.Length);
                if(encrypted!=null) Array.Clear(encrypted,0,encrypted.Length);
                if(all!=null) Array.Clear(all,0,all.Length);
            }
        }
        internal static void WriteStore(string root,string json) {
            byte[] plain=null,encrypted=null; string temp=null;
            try {
                GuardPath(root);
                if (!Directory.Exists(root)) { Directory.CreateDirectory(root); PrivateDirectory(root); }
                string p=Path.Combine(root,"accounts.dpapi"); GuardPath(p);
                plain=Utf8.GetBytes(json);
                if (plain.Length>4194304) throw new AuthFailure("CHATGPT_AUTH_STORAGE_INVALID");
                encrypted=ProtectedData.Protect(plain,Entropy,DataProtectionScope.CurrentUser);
                temp=Path.Combine(root,".auth-"+Guid.NewGuid().ToString("N")+".tmp");
                using (var s=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None,8192,FileOptions.WriteThrough)) {
                    PrivateFile(temp); s.Write(Magic,0,Magic.Length); s.Write(encrypted,0,encrypted.Length); s.Flush(true);
                }
                GuardPath(p);
                if(File.Exists(p)) File.Replace(temp,p,null); else File.Move(temp,p);
                temp=null; PrivateFile(p);
            } catch(AuthFailure) { throw; }
            catch { throw new AuthFailure("CHATGPT_AUTH_STORAGE_UNAVAILABLE"); }
            finally {
                if(plain!=null) Array.Clear(plain,0,plain.Length);
                if(encrypted!=null) Array.Clear(encrypted,0,encrypted.Length);
                if(temp!=null) { try { File.Delete(temp); } catch {} }
            }
        }
        static string Text(Dictionary<string,object> o,string k,bool required) {
            object v; if(!o.TryGetValue(k,out v)) { if(required) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); return null; }
            var s=v as string; if(s==null || (required && s.Length==0)) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); return s;
        }
        static long Integer(Dictionary<string,object> o,string k,bool required) {
            object v; if(!o.TryGetValue(k,out v)) { if(required) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); return 0; }
            if(!(v is long)) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); return (long)v;
        }
        static string OptionalLoginDisplay(Dictionary<string,object> claims,string k,int max) {
            object value; if(!claims.TryGetValue(k,out value)) return "";
            var text=value as string;
            return text!=null && text.Length<=max ? text : "";
        }
        public static Identity VerifyIdentity(string jwt,string keysJson,string clientId,string nonce,bool requireNonce,long now) {
            try {
                if (String.IsNullOrEmpty(jwt)||jwt.Length>65536 || String.IsNullOrEmpty(clientId)) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                string[] parts=jwt.Split('.'); if(parts.Length!=3) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                var header=StrictJson.Object(Utf8.GetString(UnB64(parts[0])));
                if (Text(header,"alg",true)!="RS256") throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                string kid=Text(header,"kid",true);
                if (kid.Length>256 || header.ContainsKey("jku") || header.ContainsKey("x5u") || header.ContainsKey("crit") || header.ContainsKey("b64")) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                var jwks=StrictJson.Object(keysJson); object raw;
                if(!jwks.TryGetValue("keys",out raw) || !(raw is object[])) throw new AuthFailure("CHATGPT_IDENTITY_UNAVAILABLE");
                var keys=(object[])raw; if(keys.Length>100) throw new AuthFailure("CHATGPT_IDENTITY_UNAVAILABLE");
                Dictionary<string,object> key=null; int matches=0;
                foreach(object item in keys) {
                    var candidate=item as Dictionary<string,object>; object id;
                    if(candidate!=null && candidate.TryGetValue("kid",out id) && id is string && (string)id==kid) { key=candidate; matches++; }
                }
                if(matches!=1) throw new AuthFailure(matches==0?"CHATGPT_IDENTITY_UNAVAILABLE":"CHATGPT_ID_TOKEN_INVALID");
                if(Text(key,"kty",true)!="RSA" || (key.ContainsKey("alg")&&Text(key,"alg",true)!="RS256") || (key.ContainsKey("use")&&Text(key,"use",true)!="sig")) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                if(key.TryGetValue("key_ops",out raw)) {
                    var ops=raw as object[]; bool allowed=false;
                    if(ops==null) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                    foreach(object op in ops) if(op is string && (string)op=="verify") allowed=true;
                    if(!allowed) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                }
                byte[] n=UnB64(Text(key,"n",true)), e=UnB64(Text(key,"e",true));
                int leading=0; while(leading<n.Length && n[leading]==0) leading++;
                int bits=(n.Length-leading)*8;
                if(leading<n.Length) { byte first=n[leading]; while((first&128)==0) { bits--; first=(byte)(first<<1); } }
                if(bits<2048 || bits>8192 || e.Length<1 || e.Length>4) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                uint exponent=0; foreach(byte b in e) exponent=(exponent<<8)|b;
                if(exponent<3 || exponent>Int32.MaxValue || exponent%2==0) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                if(leading>0) { byte[] trimmed=new byte[n.Length-leading]; Buffer.BlockCopy(n,leading,trimmed,0,trimmed.Length); n=trimmed; }
                try { using(var rsa=new RSACryptoServiceProvider(new CspParameters(24) { Flags=CspProviderFlags.CreateEphemeralKey })) {
                    rsa.PersistKeyInCsp=false; rsa.ImportParameters(new RSAParameters { Modulus=n, Exponent=e });
                    if(!rsa.VerifyData(Encoding.ASCII.GetBytes(parts[0]+"."+parts[1]),CryptoConfig.MapNameToOID("SHA256"),UnB64(parts[2]))) throw new AuthFailure("CHATGPT_ID_SIGNATURE_INVALID");
                } } catch(CryptographicException) { throw new AuthFailure("CHATGPT_ID_CRYPTO_UNAVAILABLE"); }
                var claims=StrictJson.Object(Utf8.GetString(UnB64(parts[1])));
                if(Text(claims,"iss",true)!="https://auth.openai.com") throw new AuthFailure("CHATGPT_ID_ISSUER_INVALID");
                if(!claims.TryGetValue("aud",out raw)) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                bool audience=false; int count=0;
                if(raw is string) { count=1; audience=(string)raw==clientId; }
                else if(raw is object[]) {
                    foreach(object a in (object[])raw) { if(!(a is string)||String.IsNullOrEmpty((string)a)) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); count++; if((string)a==clientId) audience=true; }
                } else throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                string azp=Text(claims,"azp",false);
                if(!audience || (count>1&&azp!=clientId) || (azp!=null&&azp!=clientId)) throw new AuthFailure("CHATGPT_ID_AUDIENCE_INVALID");
                long expiry=Integer(claims,"exp",true), issued=Integer(claims,"iat",true);
                // The current OpenAI SDK requires iat but does not use it as nbf.
                // Freshness of the login still depends on the exact one-time nonce,
                // and exp / any actual nbf remain hard time gates.
                if(expiry<=now-5) throw new AuthFailure("CHATGPT_ID_EXPIRED");
                if(claims.ContainsKey("nbf") && Integer(claims,"nbf",true)>now+5)
                    throw new AuthFailure("CHATGPT_ID_NOT_YET_VALID");
                if(issued<0 || expiry<=issued) throw new AuthFailure("CHATGPT_ID_TIME_ORDER");
                object nonceClaim;
                bool hasNonce=claims.TryGetValue("nonce",out nonceClaim);
                if((requireNonce || hasNonce) && (!(nonceClaim is string) || !Equal((string)nonceClaim,nonce)))
                    throw new AuthFailure("CHATGPT_ID_NONCE_INVALID");
                string subject=Text(claims,"sub",true); if(subject.Length>512) throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID");
                return new Identity { Subject=subject, Email=OptionalLoginDisplay(claims,"email",320),
                    Name=OptionalLoginDisplay(claims,"name",256) };
            } catch(AuthFailure) { throw; }
            catch { throw new AuthFailure("CHATGPT_ID_TOKEN_INVALID"); }
        }
        public static object ParseJson(string json) { return StrictJson.Parse(json); }
    }
    public sealed class StoreLease : IDisposable {
        Mutex mutex; bool held; string root;
        internal StoreLease(string value) {
            root=value;
            try {
                string identity=WindowsIdentity.GetCurrent().User.Value+"|"+root.ToUpperInvariant(); string hash;
                using(var sha=SHA256.Create()) hash=BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(identity))).Replace("-","");
                mutex=new Mutex(false,@"Local\CadAsk.SIWC."+hash);
                try { held=mutex.WaitOne(25000); } catch(AbandonedMutexException) { held=true; }
                if(!held) throw new AuthFailure("CHATGPT_AUTH_BUSY");
            } catch(AuthFailure) { Dispose(); throw; }
            catch { Dispose(); throw new AuthFailure("CHATGPT_AUTH_STORAGE_UNAVAILABLE"); }
        }
        public string Read() { if(!held) throw new AuthFailure("CHATGPT_AUTH_STORAGE_UNAVAILABLE"); return Native.ReadStore(root); }
        public void Write(string json) { if(!held) throw new AuthFailure("CHATGPT_AUTH_STORAGE_UNAVAILABLE"); Native.WriteStore(root,json); }
        public void Dispose() { if(held) { held=false; try { mutex.ReleaseMutex(); } catch {} } if(mutex!=null) { mutex.Dispose(); mutex=null; } }
        public override string ToString() { return "SIWC protected store lease"; }
    }
    public sealed class Callback {
        public string Code { get; internal set; }
        public string ClientId { get; internal set; }
        public override string ToString() { return "SIWC callback (private)"; }
    }
    public sealed class LoginAttempt {
        TcpListener listener; TcpClient current; readonly object gate=new object();
        volatile bool cancelled, waitingForBrowser; int consumed; readonly DateTime deadline;
        public string AuthorizationUrl { get; set; }
        public string RedirectUri { get; private set; }
        public string State { get; private set; }
        public string Nonce { get; private set; }
        public string Verifier { get; private set; }
        public string AccountId { get; set; }
        public string ClientId { get; set; }
        public string HostId { get; set; }
        public string ExpectedSubject { get; set; }
        public long ExpectedGeneration { get; set; }
        public string StoreRoot { get; set; }
        public bool IsNew { get; set; }
        public string RegistrationLease { get; set; }
        public bool Cancelled { get { return cancelled; } }
        public bool WaitingForBrowser { get { return waitingForBrowser && !cancelled; } }
        public string ProbeUri { get { return new Uri(RedirectUri).GetLeftPart(UriPartial.Authority)+"/auth/check"; } }
        volatile bool browserProbeSeen, callbackSeen;
        volatile string step="callback";
        public string Step { get { return step; } }
        public void MarkStep(string value) {
            switch(value) {
                case "registration": case "exchange": case "token": case "keys": case "identity":
                case "storage": case "permission": case "done": step=value; break;
                default: throw new ArgumentException("Unknown login stage");
            }
        }
        public bool BrowserProbeSeen { get { return browserProbeSeen; } }
        public bool CallbackSeen { get { return callbackSeen; } }
        public LoginAttempt() {
            try {
                State=Native.RandomValue(); Nonce=Native.RandomValue(); Verifier=Native.RandomValue();
                listener=new TcpListener(IPAddress.Loopback,0); listener.Server.ExclusiveAddressUse=true; listener.Start(4);
                int port=((IPEndPoint)listener.LocalEndpoint).Port;
                RedirectUri="http://127.0.0.1:"+port.ToString(CultureInfo.InvariantCulture)+"/auth/callback";
                deadline=DateTime.UtcNow.AddMinutes(10);
            } catch { Stop(); throw new AuthFailure("CHATGPT_CALLBACK_UNAVAILABLE"); }
        }
        public void Check() { if(cancelled) throw new AuthFailure("CHATGPT_LOGIN_CANCELLED"); if(DateTime.UtcNow>deadline) throw new AuthFailure("CHATGPT_LOGIN_TIMEOUT"); }
        public void Stop() {
            cancelled=true; waitingForBrowser=false;
            lock(gate) { try { if(current!=null) current.Close(); } catch {} try { if(listener!=null) listener.Stop(); } catch {} }
            State=null; Nonce=null; Verifier=null; AuthorizationUrl=null;
        }
        static Dictionary<string,string> Query(string target) {
            var d=new Dictionary<string,string>(StringComparer.Ordinal);
            int q=target.IndexOf('?'); if(q<0) return d;
            foreach(string item in target.Substring(q+1).Split('&')) {
                if(item.Length==0) continue; int eq=item.IndexOf('=');
                string k=Uri.UnescapeDataString((eq<0?item:item.Substring(0,eq)).Replace('+',' '));
                string v=Uri.UnescapeDataString((eq<0?"":item.Substring(eq+1)).Replace('+',' '));
                if(d.ContainsKey(k)) throw new AuthFailure("CHATGPT_CALLBACK_INVALID"); d.Add(k,v);
            }
            return d;
        }
        static void Reply(NetworkStream stream,int status,bool probe=false) {
            // No callback parameters are reflected. Remove the query from browser history.
            string script="history.replaceState(null,'','/auth/complete');"; string hash;
            using(var sha=SHA256.Create()) hash=Convert.ToBase64String(sha.ComputeHash(Encoding.ASCII.GetBytes(script)));
            string body=status==200?"<!doctype html><html lang=ko><meta charset=utf-8><title>공사자료 AI 검토 도우미</title><h1>공사자료 AI 검토 도우미</h1><p>로그인 정보가 앱에 전달됐어요. 이 탭은 닫아도 됩니다. 연결 완료 여부는 앱에서 확인하세요.</p><script>"+script+"</script>":"로그인 결과를 받지 못했어요. 앱에서 다시 연결해 주세요.";
            if(probe) body="<!doctype html><html lang=ko><meta charset=utf-8><title>공사자료 AI 검토 도우미 · 연결 확인</title><h1>공사자료 AI 검토 도우미 · 로컬 연결 정상</h1><p>원래 ChatGPT 탭에서 로그인을 계속하세요. 이 화면은 로그인 완료를 뜻하지 않습니다.</p>";
            byte[] payload=Encoding.UTF8.GetBytes(body);
            string headers="HTTP/1.1 "+status+" "+(status==200?"OK":"Invalid Request")+"\r\nConnection: close\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; script-src 'sha256-"+hash+"'; frame-ancestors 'none'; base-uri 'none'\r\nContent-Length: "+payload.Length+"\r\n\r\n";
            byte[] h=Encoding.ASCII.GetBytes(headers); stream.Write(h,0,h.Length); stream.Write(payload,0,payload.Length); stream.Flush();
        }
        public Callback WaitCallback() {
            if(Interlocked.Exchange(ref consumed,1)!=0) throw new AuthFailure("CHATGPT_LOGIN_ALREADY_USED");
            Check();
            waitingForBrowser=true;
            for(;;) {
                Check();
                try {
                    if(!listener.Pending()) { Thread.Sleep(30); continue; }
                    lock(gate) { Check(); current=listener.AcceptTcpClient(); }
                    using(TcpClient client=current) {
                        var peer=client.Client.RemoteEndPoint as IPEndPoint;
                        if(peer==null || !IPAddress.IsLoopback(peer.Address)) continue;
                        using(NetworkStream stream=client.GetStream()) {
                            stream.ReadTimeout=1500; stream.WriteTimeout=1500;
                            var bytes=new List<byte>(); int value;
                            while(bytes.Count<16384 && (value=stream.ReadByte())>=0) {
                                bytes.Add((byte)value); int n=bytes.Count;
                                if(n>=4 && bytes[n-4]==13 && bytes[n-3]==10 && bytes[n-2]==13 && bytes[n-1]==10) break;
                            }
                            if(bytes.Count>=16384) { Reply(stream,400); continue; }
                            string raw=Encoding.ASCII.GetString(bytes.ToArray());
                            string[] lines=raw.Split(new string[]{"\r\n"},StringSplitOptions.None), first=lines[0].Split(' ');
                            string host=null; bool bad=false;
                            foreach(string line in lines) if(line.StartsWith("Host:",StringComparison.OrdinalIgnoreCase)) { if(host!=null) bad=true; host=line.Substring(5).Trim(); }
                            var redirect=new Uri(RedirectUri);
                            if(!bad && first.Length==3 && first[0]=="GET" && first[2].StartsWith("HTTP/1.",StringComparison.Ordinal) && host==redirect.Authority && first[1]=="/auth/check") {
                                Reply(stream,200,true); browserProbeSeen=true; continue;
                            }
                            if(bad || first.Length!=3 || first[0]!="GET" || !first[2].StartsWith("HTTP/1.",StringComparison.Ordinal) || host!=redirect.Authority || !first[1].StartsWith("/auth/callback?",StringComparison.Ordinal) || first[1].IndexOf('#')>=0) { Reply(stream,404); continue; }
                            Dictionary<string,string> query;
                            try { query=Query(first[1]); } catch(AuthFailure) { Reply(stream,400); continue; }
                            string state; if(!query.TryGetValue("state",out state)||!Native.Equal(state,State)) { Reply(stream,400); continue; }
                            callbackSeen=true;
                            string error;
                            if(query.TryGetValue("error",out error)) { Reply(stream,200); throw new AuthFailure(error=="access_denied"?"CHATGPT_LOGIN_DENIED":"CHATGPT_AUTHORIZATION_FAILED"); }
                            string code,returned; query.TryGetValue("code",out code); query.TryGetValue("client_id",out returned);
                            string selected=returned??ClientId;
                            if(String.IsNullOrEmpty(code)||code.Length>8192 || String.IsNullOrEmpty(selected)||selected=="dynamic_agent_client"||selected.Length>200 || !System.Text.RegularExpressions.Regex.IsMatch(selected,"^[A-Za-z0-9_-]+$") || (!IsNew&&returned!=null&&returned!=ClientId)) { Reply(stream,200); throw new AuthFailure("CHATGPT_REGISTRATION_INCOMPLETE"); }
                            waitingForBrowser=false;
                            Reply(stream,200); return new Callback { Code=code, ClientId=selected };
                        }
                    }
                } catch(AuthFailure) { throw; }
                catch(IOException) { Check(); }
                catch { Check(); throw new AuthFailure("CHATGPT_CALLBACK_UNAVAILABLE"); }
                finally { lock(gate) { current=null; } }
            }
        }
        public override string ToString() { return "SIWC login attempt (private)"; }
    }
    // A small bounded JSON parser rejects duplicate members before any JWT claim is used.
    internal sealed class StrictJson {
        readonly string text; int pos; int depth;
        StrictJson(string value) { text=value; if(value==null||value.Length>1048576) throw new AuthFailure("CHATGPT_JSON_INVALID"); }
        public static object Parse(string json) { var p=new StrictJson(json); object value=p.Value(); p.White(); if(p.pos!=p.text.Length) p.Bad(); return value; }
        public static Dictionary<string,object> Object(string json) { var result=Parse(json) as Dictionary<string,object>; if(result==null) throw new AuthFailure("CHATGPT_JSON_INVALID"); return result; }
        void Bad() { throw new AuthFailure("CHATGPT_JSON_INVALID"); }
        void White() { while(pos<text.Length&&(text[pos]==' '||text[pos]=='\t'||text[pos]=='\r'||text[pos]=='\n')) pos++; }
        bool Take(char c) { White(); if(pos<text.Length&&text[pos]==c) { pos++; return true; } return false; }
        object Value() {
            White(); if(pos>=text.Length||++depth>32) Bad(); object value=null; char c=text[pos];
            if(c=='{') {
                pos++; var obj=new Dictionary<string,object>(StringComparer.Ordinal);
                if(!Take('}')) for(;;) { White(); if(pos>=text.Length||text[pos]!='"') Bad(); string key=String(); if(!Take(':')||obj.ContainsKey(key)) Bad(); obj.Add(key,Value()); if(Take('}')) break; if(!Take(',')) Bad(); }
                value=obj;
            } else if(c=='[') {
                pos++; var arr=new List<object>();
                if(!Take(']')) for(;;) { if(arr.Count>10000) Bad(); arr.Add(Value()); if(Take(']')) break; if(!Take(',')) Bad(); }
                value=arr.ToArray();
            } else if(c=='"') value=String();
            else if(c=='t'&&Literal("true")) value=true;
            else if(c=='f'&&Literal("false")) value=false;
            else if(c=='n'&&Literal("null")) value=null;
            else {
                int start=pos; if(c=='-') pos++; if(pos>=text.Length) Bad();
                if(text[pos]=='0') pos++; else { if(text[pos]<'1'||text[pos]>'9') Bad(); while(pos<text.Length&&text[pos]>='0'&&text[pos]<='9') pos++; }
                bool fractional=false;
                if(pos<text.Length&&text[pos]=='.') { fractional=true; pos++; int before=pos; while(pos<text.Length&&text[pos]>='0'&&text[pos]<='9') pos++; if(pos==before) Bad(); }
                if(pos<text.Length&&(text[pos]=='e'||text[pos]=='E')) { fractional=true; pos++; if(pos<text.Length&&(text[pos]=='+'||text[pos]=='-')) pos++; int before=pos; while(pos<text.Length&&text[pos]>='0'&&text[pos]<='9') pos++; if(pos==before) Bad(); }
                string number=text.Substring(start,pos-start); long integer; double real;
                if(!fractional&&Int64.TryParse(number,NumberStyles.AllowLeadingSign,CultureInfo.InvariantCulture,out integer)) value=integer;
                else if(Double.TryParse(number,NumberStyles.Float,CultureInfo.InvariantCulture,out real)&&!Double.IsInfinity(real)&&!Double.IsNaN(real)) value=real; else Bad();
            }
            depth--; return value;
        }
        bool Literal(string value) { if(pos+value.Length>text.Length||text.Substring(pos,value.Length)!=value) { Bad(); return false; } pos+=value.Length; return true; }
        string String() {
            pos++; var result=new StringBuilder(); bool end=false;
            while(pos<text.Length) {
                char c=text[pos++]; if(c=='"') { end=true; break; } if(c<32) Bad();
                if(c=='\\') {
                    if(pos>=text.Length) Bad(); c=text[pos++];
                    switch(c) { case '"': case '\\': case '/': break; case 'b': c='\b'; break; case 'f': c='\f'; break; case 'n': c='\n'; break; case 'r': c='\r'; break; case 't': c='\t'; break;
                    case 'u': int n; if(pos+4>text.Length||!Int32.TryParse(text.Substring(pos,4),NumberStyles.HexNumber,CultureInfo.InvariantCulture,out n)) { Bad(); n=0; } c=(char)n; pos+=4; break;
                    default: Bad(); break; }
                }
                result.Append(c);
            }
            if(!end) Bad(); return result.ToString();
        }
    }
}
