// Reproducible local read workload. Setup accounts only in a dedicated QA database.
const fs = require('node:fs/promises');
const { performance } = require('node:perf_hooks');
const base = (process.argv[2] || 'http://127.0.0.1:5195').replace(/\/$/, '');
const output = process.argv[3] || '.local/pz-20261204/multiuser-load.json';
if (!/^http:\/\/127\.0\.0\.1:5195$/.test(base)) throw Error('This scenario is restricted to the isolated local QA port 5195.');
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
async function request(path, jar, options = {}) {
  const headers = { ...options.headers, Cookie: [...jar].map(([k,v])=>`${k}=${v}`).join('; ') };
  const response = await fetch(base + path, { ...options, headers, signal: AbortSignal.timeout(30000) });
  for (const raw of response.headers.getSetCookie()) {
    const [pair] = raw.split(';'); const split = pair.indexOf('=');
    jar.set(pair.slice(0,split),pair.slice(split+1));
  }
  return response;
}
function percentile(values, p) { return values[Math.max(0,Math.ceil(values.length*p)-1)]; }
(async()=>{
  const report={startedAt:new Date().toISOString(),baseUrl:base,database:'BeautySpace_DockerQA_20261204',
    scenario:'Alternating GET /api/catalog/services and GET /api/appointments; separate CLIENT accounts and cookie jars',
    users:100,requestsPerUser:200,thinkTimeMs:10,loginRateLimitRespected:true,authenticationRetries429:0,profiles:[]};
  const jars=[];
  for(let i=1;i<=100;i++) {
    const jar=new Map();const login=`load${String(i).padStart(3,'0')}`;
    const csrf=await (await request('/api/auth/csrf',jar)).json();
    for(let attempt=0;;attempt++) {
      const response=await request('/api/auth/login',jar,{method:'POST',headers:{'Content-Type':'application/json','X-CSRF-TOKEN':csrf.token},body:JSON.stringify({login,password:'Client123'})});
      if(response.status===429 && attempt<8){report.authenticationRetries429++;await response.text();await delay(10000);continue;}
      if(response.status!==200)throw Error(`Login ${login}: HTTP ${response.status}`);
      await response.text();break;
    }
    jars.push(jar);
    if(i%20===0)console.log(`Prepared independent sessions: ${i}`);
  }
  for(const users of [1,10,50,100]) {
    // Warm-up is excluded from measured latency.
    await (await request('/api/catalog/services',jars[0])).text();
    const records=[];const start=performance.now();
    await Promise.all(jars.slice(0,users).map(async(jar,user)=>{
      for(let i=0;i<report.requestsPerUser;i++){
        const path=i%2?'/api/appointments':'/api/catalog/services';const at=performance.now();
        try{const response=await request(path,jar);const payload=await response.json();
          records.push({user:user+1,path,status:response.status,validArray:Array.isArray(payload),ms:performance.now()-at});
        }catch(error){records.push({user:user+1,path,status:0,validArray:false,ms:performance.now()-at,error:error.message});}
        await delay(report.thinkTimeMs);
      }
    }));
    const elapsed=(performance.now()-start)/1000;const latencies=records.map(x=>x.ms).sort((a,b)=>a-b);
    const statuses={};for(const r of records)statuses[r.status]=(statuses[r.status]||0)+1;
    const success=records.filter(x=>x.status===200&&x.validArray).length;
    const row={users,requests:records.length,success,errors:records.length-success,statuses,durationSeconds:+elapsed.toFixed(3),
      requestsPerSecond:+(records.length/elapsed).toFixed(2),p50ms:+percentile(latencies,.5).toFixed(2),p95ms:+percentile(latencies,.95).toFixed(2),maxMs:+latencies.at(-1).toFixed(2)};
    row.passed=row.errors===0&&row.p95ms<=2000;report.profiles.push(row);
    console.log(JSON.stringify(row));await delay(1000);
  }
  report.finishedAt=new Date().toISOString();report.passed=report.profiles.every(x=>x.passed);
  report.scope='Short local HTTP read workload; no browser rendering, booking writes or maximum sustainable capacity measurement.';
  await fs.writeFile(output,JSON.stringify(report,null,2));
  if(!report.passed)process.exitCode=1;
})().catch(error=>{console.error(error.message);process.exitCode=1;});
