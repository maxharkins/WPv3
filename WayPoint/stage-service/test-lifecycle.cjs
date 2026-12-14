// Simulation only: node stage-service/test-lifecycle.cjs
const {spawn} = require('node:child_process');
const net = require('node:net');
const assert = require('node:assert/strict');
const path = require('node:path');
const delay = ms => new Promise(resolve => setTimeout(resolve,ms));
const children = [];
function launch(timeout) {
    const child = spawn(process.env.WP_STAGE_TEST_EXE || path.join(__dirname,'build','proscan-service.exe'),
        ['--simulate','--tcp-port','49316','--idle-exit-ms',String(timeout)],{windowsHide:true});
    children.push(child);
    child.output='';
    child.stdout.on('data',b=>child.output+=b);
    child.stderr.on('data',b=>child.output+=b);
    return child;
}
async function connect() {
    const socket = net.createConnection({host:'127.0.0.1',port:49316});
    await new Promise((resolve,reject)=>{socket.once('connect',resolve);socket.once('error',reject);});
    socket.on('data',()=>{});
    return socket;
}
(async()=>{
    const managed=launch(1500);
    await delay(400);
    let socket=await connect();
    await delay(2000);
    assert.equal(managed.exitCode,null,'Connected service exited');
    socket.destroy();
    await delay(600);
    socket=await connect();
    await delay(500);
    assert.equal(managed.exitCode,null,'Reconnect grace failed');
    socket.destroy();
    await delay(3000);
    assert.equal(managed.exitCode,0,managed.output);
    const unused=launch(500);
    await delay(1800);
    assert.equal(unused.exitCode,0,unused.output);
    console.log('PASS: connected lifetime, reconnect grace, disconnect cleanup, unused startup cleanup');
})().catch(error=>{console.error(error);process.exitCode=1;})
    .finally(()=>{for(const child of children)if(child.exitCode===null)child.kill();});
