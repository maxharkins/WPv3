using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Runtime.CompilerServices;

[assembly: InternalsVisibleTo("stage-transport-tests")]

namespace WayPointTransportV2 {
    // Immutable telemetry. Its age keeps increasing even if both peers stop.
    public sealed class StageStateFrame {
        public readonly string Json, Session;
        public readonly double Sequence, ReceiveIntervalMs;
        private readonly Stopwatch clock;
        private readonly double generatedAt;
        internal StageStateFrame(string json, string session, double sequence,
            Stopwatch clock, double generatedAt, double interval) {
            Json=json; Session=session; Sequence=sequence; this.clock=clock;
            this.generatedAt=generatedAt; ReceiveIntervalMs=interval;
        }
        public double AgeMs { get { return Math.Max(0,clock.Elapsed.TotalMilliseconds-generatedAt); } }
    }
    public sealed class StageReadBatch {
        public readonly StageStateFrame State;
        public readonly string[] Events;
        public readonly bool Connected;
        public readonly string Fault;
        internal StageReadBatch(StageStateFrame state,string[] events,bool connected,string fault) {
            State=state; Events=events; Connected=connected; Fault=fault;
        }
    }
    public sealed class StageTransportClient : IDisposable {
        private sealed class Request {
            internal string Session, Id, Operation;
        }
        private readonly object gate=new object();
        private readonly TcpClient socket=new TcpClient();
        private readonly Stopwatch clock=Stopwatch.StartNew();
        private readonly Queue<Request> writes=new Queue<Request>();
        private readonly Queue<string> events=new Queue<string>();
        private readonly JavaScriptSerializer json=new JavaScriptSerializer();
        private readonly NetworkStream stream;
        private readonly Thread worker;
        private StageStateFrame latest;
        private string session="",fault="";
        private double offset=Double.PositiveInfinity,lastReceipt=0,lastStateReceipt=Double.NaN,lastPing=-1000;
        private long nextId=0;
        private double ackSequence;
        private bool ackNeeded;
        private bool connected=true;
        private volatile bool stopping;
        public StageTransportClient(string host,int port) {
            if(host!="127.0.0.1")throw new ArgumentException("Stage connections must use 127.0.0.1");
            try {
                IAsyncResult attempt=socket.BeginConnect(host,port,null,null);
                try {
                    if(!attempt.AsyncWaitHandle.WaitOne(200))throw new TimeoutException("Local stage service connection timed out");
                    socket.EndConnect(attempt);
                } finally { attempt.AsyncWaitHandle.Close(); }
                socket.NoDelay=true; stream=socket.GetStream(); stream.WriteTimeout=200;
                json.MaxJsonLength=262144;
                worker=new Thread(Run); worker.IsBackground=true; worker.Name="WayPoint XY transport";
                worker.Start();
            } catch { socket.Close();throw; }
        }
        public bool Connected { get { lock(gate)return connected; } }
        // The lock protects only memory. No network I/O or MATLAB callback is
        // performed while holding it. Commands, ACKs and PINGs share one FIFO/ID allocator.
        public string Send(string operation,string expectedSession) {
            if(!(operation=="STOP" || operation.StartsWith("MOVE ",StringComparison.Ordinal)))
                throw new ArgumentException("Only MOVE and STOP are accepted from MATLAB");
            lock(gate) {
                if(!connected || stopping)throw new InvalidOperationException("Stage transport disconnected");
                if(session.Length==0 || session!=expectedSession)throw new InvalidOperationException("Stage controller session changed before command submission");
                return Enqueue(operation,expectedSession);
            }
        }
        private string Enqueue(string operation,string targetSession) {
            if(writes.Count>=16)throw new InvalidOperationException("Stage socket write backlog exceeded limit");
            if(nextId>=999999999999999L)throw new InvalidOperationException("Stage request IDs exhausted");
            string id=(++nextId).ToString(CultureInfo.InvariantCulture);
            writes.Enqueue(new Request {Session=targetSession,Id=id,Operation=operation});
            return id;
        }
        public StageReadBatch Capture() {
            lock(gate) {
                string[] pending=events.ToArray(); events.Clear();
                return new StageReadBatch(latest,pending,connected,fault);
            }
        }
        private static double Number(Dictionary<string,object> frame,string key) {
            double value=Convert.ToDouble(frame[key],CultureInfo.InvariantCulture);
            if(Double.IsNaN(value)||Double.IsInfinity(value))throw new FormatException("Invalid stage number: "+key);
            return value;
        }
        private void Receive(string line) {
            Dictionary<string,object> frame=json.Deserialize<Dictionary<string,object>>(line);
            if(Number(frame,"v")!=1)throw new FormatException("Unsupported stage protocol");
            string type=(string)frame["type"];
            double received=clock.Elapsed.TotalMilliseconds;
            lock(gate) {
                lastReceipt=received;
                if(type=="state") {
                    string newSession=(string)frame["session"];
                    double sequence=Number(frame,"sequence"),serviceMs=Number(frame,"service_ms");
                    if(newSession!=session) {
                        session=newSession; offset=Double.PositiveInfinity; lastStateReceipt=Double.NaN;
                        // A session change invalidates queued requests. Never replay them.
                        writes.Clear(); latest=null;
                    }
                    if(latest==null || sequence>latest.Sequence) {
                        offset=Math.Min(offset,received-serviceMs);
                        double interval=Double.IsNaN(lastStateReceipt)?Double.NaN:received-lastStateReceipt;
                        latest=new StageStateFrame(line,session,sequence,clock,serviceMs+offset,interval);
                        lastStateReceipt=received;
                    }
                    ackSequence=sequence;ackNeeded=true;
                } else if(type=="event") {
                    if(events.Count>=256)throw new InvalidOperationException("Stage event backlog exceeded limit");
                    events.Enqueue(line);
                } else throw new FormatException("Unexpected stage message");
            }
        }
        internal static int AvailableOrClosed(Socket socket,int sampledAvailable) {
            if(sampledAvailable==0 && socket.Poll(0,SelectMode.SelectRead)) {
                // Readable can mean data arrived AFTER the first Available read.
                // Only readability with zero bytes after Poll establishes EOF.
                sampledAvailable=socket.Available;
                if(sampledAvailable==0)return -1;
            }
            return sampledAvailable;
        }
        private void Run() {
            byte[] bytes=new byte[8192]; StringBuilder buffer=new StringBuilder();
            try {
                while(!stopping) {
                    int available=AvailableOrClosed(socket.Client,socket.Available);
                    if(available<0)
                        throw new InvalidOperationException("Stage service closed the connection");
                    if(available>0) {
                        int count=stream.Read(bytes,0,Math.Min(bytes.Length,available));
                        if(count==0)throw new InvalidOperationException("Stage service closed the connection");
                        for(int i=0;i<count;i++) {
                            if(bytes[i]==10) { if(buffer.Length>0)Receive(buffer.ToString()); buffer.Length=0; }
                            else { buffer.Append((char)bytes[i]);if(buffer.Length>262144)throw new FormatException("Stage frame exceeded limit"); }
                        }
                    }
                    lock(gate) {
                        double now=clock.Elapsed.TotalMilliseconds;
                        if(now-lastReceipt>2000)throw new TimeoutException("Stage service heartbeat timed out");
                        if(ackNeeded) {
                            Enqueue("ACK "+ackSequence.ToString("0",CultureInfo.InvariantCulture),session);
                            ackNeeded=false;
                        }
                        if(session.Length>0 && now-lastPing>=500) { Enqueue("PING",session);lastPing=now; }
                    }
                    for(int i=0;i<16;i++) {
                        Request request;
                        lock(gate) {
                            if(writes.Count==0)break;
                            request=writes.Dequeue();
                            if(request.Session!=session)continue;
                        }
                        byte[] wire=Encoding.ASCII.GetBytes("WP1 "+request.Session+" "+request.Id+" "+request.Operation+"\n");
                        stream.Write(wire,0,wire.Length);
                    }
                    Thread.Sleep(2);
                }
            } catch(Exception e) {
                lock(gate) { connected=false;fault=e.Message;writes.Clear(); }
            } finally { lock(gate)connected=false; socket.Close(); }
        }
        public void Dispose() {
            stopping=true;
            lock(gate) { connected=false;writes.Clear(); }
            socket.Close();
            if(worker!=null && worker!=Thread.CurrentThread)worker.Join(250);
        }
    }
}
