const fs = require('fs');
const path = require('path');
// STL coordinates are unitless. Thickness is measured normal to the sine curve.
const length = 1500, amplitude = 100, cycles = 3, thickness = 30, height = 20;
const segments = 3000, k = 2 * Math.PI * cycles / length;
const rings = [];
for (let i = 0; i <= segments; i++) {
  const x = length * i / segments, y = amplitude * Math.sin(k * x);
  const slope = amplitude * k * Math.cos(k * x);
  const nx = -slope / Math.hypot(1, slope), ny = 1 / Math.hypot(1, slope);
  rings.push([
    [x-nx*thickness/2,y-ny*thickness/2,0],
    [x+nx*thickness/2,y+ny*thickness/2,0],
    [x+nx*thickness/2,y+ny*thickness/2,height],
    [x-nx*thickness/2,y-ny*thickness/2,height]
  ]);
}
const triangles = [];
function quad(a,b,c,d) { triangles.push([a,b,c],[a,c,d]); }
for (let i=0;i<segments;i++) for(let j=0;j<4;j++) {
  const q=(j+1)%4;
  quad(rings[i][j],rings[i][q],rings[i+1][q],rings[i+1][j]);
}
quad(...[...rings[0]].reverse());
quad(...rings[segments]);
const buffer=Buffer.alloc(84+50*triangles.length);
buffer.write('Three-cycle sinusoid; span 1500; amplitude 100; normal width 30; height 20');
buffer.writeUInt32LE(triangles.length,80);
triangles.forEach((t,i)=>{
  const u=t[1].map((v,j)=>v-t[0][j]), v=t[2].map((v,j)=>v-t[0][j]);
  const n=[u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0]];
  const m=Math.hypot(...n);
  [...n.map(x=>x/m),...t.flat()].forEach((x,j)=>buffer.writeFloatLE(x,84+50*i+4*j));
});
const out=__dirname;
fs.writeFileSync(path.join(out,'sinusoid-strip.stl'),buffer);
// Verify closed, consistently oriented triangle mesh and positive volume.
const edges=new Map(); let volume=0;
for(const [a,b,c] of triangles){
  volume+=(a[0]*(b[1]*c[2]-b[2]*c[1])+a[1]*(b[2]*c[0]-b[0]*c[2])+a[2]*(b[0]*c[1]-b[1]*c[0]))/6;
  for(const [p,q] of [[a,b],[b,c],[c,a]]){
    const s=p.join(','),t=q.join(','),key=s<t?s+'|'+t:t+'|'+s;
    const e=edges.get(key)||[0,0];e[0]++;e[1]+=s<t?1:-1;edges.set(key,e);
  }
}
if([...edges.values()].some(([n,d])=>n!==2||d!==0)||volume<=0)throw Error('Mesh validation failed');
const project=([x,y,z])=>[80+x*.66+y*.21,255+y*.62-x*.055-z*1.3];
const points=ps=>ps.map(p=>project(p).join(',')).join(' ');
let svg='<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="470" viewBox="0 0 1200 470"><rect width="1200" height="470" fill="#f5f7fb"/><text x="55" y="48" font-family="Arial" font-size="26" fill="#152a40">Three-cycle sinusoid · rectangular strip</text><text x="55" y="81" font-family="Arial" font-size="18" fill="#526477">1,500 span · 100 amplitude · 30 thickness · 20 extrusion</text>';
for(let i=0;i<segments;i+=5){const a=rings[i],b=rings[Math.min(i+5,segments)];
  svg+=`<polygon points="${points([a[0],b[0],b[3],a[3]])}" fill="#186578"/>`;
  svg+=`<polygon points="${points([a[1],a[2],b[2],b[1]])}" fill="#1b7387"/>`;
}
svg+=`<polygon points="${points([...rings.map(r=>r[3]),...rings.map(r=>r[2]).reverse()])}" fill="#44b5c7" stroke="#14576c" stroke-width="1"/>`;
svg+=`<polygon points="${points(rings[0])}" fill="#13566d"/>`;
svg+='<text x="55" y="421" font-family="Arial" font-size="16" fill="#526477">Constant width follows the curve; flat top and bottom; square-cut ends.</text><text x="55" y="447" font-family="Arial" font-size="14" fill="#526477">STL is unitless. The 1,500-unit span is measured along the sine centerline’s X axis.</text></svg>';
fs.writeFileSync(path.join(out,'sinusoid-strip-preview.svg'),svg);
console.log(JSON.stringify({triangles:triangles.length,watertight:true,volume,stl:path.join(out,'sinusoid-strip.stl')}));
