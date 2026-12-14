using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using WayPointTransportV2;

class StageTransportTests {
    sealed class Peer : IDisposable {
        readonly TcpListener listener=new TcpListener(IPAddress.Loopback,0);
        readonly TcpClient socket;
        readonly NetworkStream stream;
        readonly Thread reader;
        readonly object gate=new object();
        readonly List<string> requests=new List<string>();
        internal readonly Stopwatch Clock=Stopwatch.StartNew();
        internal readonly StageTransportClient Client;
        internal Peer() {
            listener.Start();
            Client=new StageTransportClient("127.0.0.1",((IPEndPoint)listener.LocalEndpoint).Port);
            socket=listener.AcceptTcpClient();socket.NoDelay=true;stream=socket.GetStream();
            reader=new Thread(Read);reader.IsBackground=true;reader.Start();
        }
        void Read() {
            try {
                byte[] bytes=new byte[4096];StringBuilder buffer=new StringBuilder();
                int count;
                while((count=stream.Read(bytes,0,bytes.Length))>0) {
                    for(int i=0;i<count;i++) {
                        if(bytes[i]==10) { lock(gate)requests.Add(buffer.ToString());buffer.Length=0; }
                        else buffer.Append((char)bytes[i]);
                    }
                }
            } catch { }
        }
        internal string[] Requests {get {lock(gate)return requests.ToArray();}}
        internal void Send(string json) { byte[] data=Encoding.ASCII.GetBytes(json+"\n");stream.Write(data,0,data.Length); }
        internal void State(string session,int sequence,double? serviceMs=null) {
            Send("{\"v\":1,\"type\":\"state\",\"session\":\""+session+"\",\"sequence\":"+sequence+
                ",\"service_ms\":"+(serviceMs??Clock.Elapsed.TotalMilliseconds).ToString("R",CultureInfo.InvariantCulture)+"}");
        }
        internal void Event(string session,string id,string phase) {
            Send("{\"v\":1,\"type\":\"event\",\"session\":\""+session+"\",\"id\":\""+id+"\",\"phase\":\""+phase+"\"}");
        }
        internal void Close() {socket.Close();}
        public void Dispose() {Client.Dispose();socket.Close();listener.Stop();reader.Join(250);}
    }
    static void Require(bool test,string message) {if(!test)throw new Exception(message);}
    static void Until(Func<bool> check,string message) {
        Stopwatch clock=Stopwatch.StartNew();while(!check()) {if(clock.ElapsedMilliseconds>1500)throw new Exception(message);Thread.Sleep(2);}
    }
    static void Main() {
        var listener=new TcpListener(IPAddress.Loopback,0);listener.Start();
        using(var sender=new TcpClient()) {
            sender.Connect(IPAddress.Loopback,((IPEndPoint)listener.LocalEndpoint).Port);
            using(var receiver=listener.AcceptTcpClient()) {
                Require(receiver.Available==0,"Expected an initial empty socket");
                sender.GetStream().WriteByte(42);
                Until(()=>receiver.Available>0,"Race test byte did not arrive");
                Require(StageTransportClient.AvailableOrClosed(receiver.Client,0)>0,
                    "Data arriving between Available and Poll was mistaken for disconnect");
                Require(receiver.GetStream().ReadByte()==42,"Race test byte lost");
                sender.Client.Shutdown(SocketShutdown.Send);
                Until(()=>receiver.Client.Poll(0,SelectMode.SelectRead),"Real EOF did not arrive");
                Require(StageTransportClient.AvailableOrClosed(receiver.Client,0)==-1,"Real disconnect not detected");
            }
        }
        listener.Stop();
        Console.WriteLine("PASS: stale Available=0 plus newly readable data stays connected; genuine EOF disconnects");
        using(Peer peer=new Peer()) {
            peer.State("one",1);Until(()=>peer.Client.Capture().State!=null,"Initial snapshot missing");
            for(int i=2;i<=100;i++)peer.State("one",i);
            Until(()=>peer.Client.Capture().State.Sequence==100,"Latest state not replaced");
            peer.Event("one","10","accepted");peer.Event("one","10","completed");
            Thread.Sleep(50);StageReadBatch batch=peer.Client.Capture();
            Require(batch.State.Sequence==100 && batch.Events.Length==2,"Events lost/coalesced with state");
            Require(peer.Client.Capture().Events.Length==0,"Events delivered twice");
            double age=batch.State.AgeMs;Thread.Sleep(60);
            Require(batch.State.AgeMs>=age+40,"Snapshot age froze when producer stopped");
            string id=peer.Client.Send("MOVE ABS 1 2 0","one");
            Until(()=>Array.Exists(peer.Requests,s=>s.Contains(" "+id+" MOVE ABS 1 2 0")),"MOVE not written");
            peer.State("two",101);
            Until(()=>peer.Client.Capture().State.Session=="two","Session change not exposed");
            bool rejected=false;try {peer.Client.Send("MOVE ABS 3 4 0","one");}catch(InvalidOperationException){rejected=true;}
            Require(rejected,"Old controller session accepted a MOVE");
            Thread.Sleep(550);long previous=0;int moves=0;
            foreach(string request in peer.Requests) {
                string[] fields=request.Split(' ');long next=Int64.Parse(fields[2]);
                Require(next>previous,"ACK/PING/MOVE request IDs reordered");previous=next;
                if(fields[3]=="MOVE")moves++;
            }
            Require(moves==1,"MOVE replayed during session change");
            peer.Close();Until(()=>!peer.Client.Connected,"Socket close not detected");
        }
        using(Peer peer=new Peer()) {
            peer.State("one",1,0);Until(()=>peer.Client.Capture().State!=null,"Initial state missing");
            Thread.Sleep(120);peer.State("one",2,0);
            Until(()=>peer.Client.Capture().State.Sequence==2,"Delayed state missing");
            Require(peer.Client.Capture().State.AgeMs>100,"Receipt made old service timestamp fresh");
            Thread.Sleep(2100);Require(!peer.Client.Connected,"Silent peer did not time out independently");
        }
        using(Peer peer=new Peer()) {
            peer.Send("malformed-json");Until(()=>!peer.Client.Connected,"Malformed frame accepted");
        }
        using(Peer peer=new Peer()) {
            for(int i=0;i<257;i++)peer.Event("one",i.ToString(),"completed");
            Until(()=>!peer.Client.Connected,"Event overflow did not fault");
            StageReadBatch batch=peer.Client.Capture();
            Require(batch.Events.Length==256 && batch.Fault.Contains("backlog"),"Event queue was not bounded");
        }
        Console.WriteLine("PASS: latest snapshot, retained events, growing age, ordered ACK/PING/MOVE IDs, session guard, no replay, disconnect, timeout, malformed frame, bounded event overflow");
    }
}
