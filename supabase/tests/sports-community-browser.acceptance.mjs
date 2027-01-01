import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { chromium } from 'playwright';

const apiUrl=(process.env.API_URL||'').replace(/\/$/,'');
const anonKey=process.env.ANON_KEY, serviceKey=process.env.SERVICE_ROLE_KEY;
assert.ok(apiUrl&&anonKey&&serviceKey,'disposable Supabase credentials required');
assert.ok(apiUrl.startsWith('http://127.0.0.1:'),'refusing non-local database');
const base=process.env.MAAREF_PREVIEW_URL||'http://127.0.0.1:4173';
const tag='sports-community-'+randomUUID().slice(0,8);
const password='Maaref-'+randomUUID()+'-aA1!';
async function req(path,{method='GET',key=anonKey,token=key,body,prefer}={}) {
 const headers={apikey:key,Authorization:'Bearer '+token};
 if(body!==undefined) headers['Content-Type']='application/json';
 if(prefer) headers.Prefer=prefer;
 const res=await fetch(apiUrl+path,{method,headers,body:body===undefined?undefined:JSON.stringify(body)});
 const raw=await res.text(); let data=raw; try{data=raw?JSON.parse(raw):null}catch{}
 assert.ok(res.ok,'HTTP '+res.status+' '+path+': '+JSON.stringify(data)); return data;
}
async function user(label) {
 const email=tag+'-'+label+'@example.invalid';
 const created=await req('/auth/v1/admin/users',{method:'POST',key:serviceKey,token:serviceKey,body:{email,password,email_confirm:true}});
 const session=await req('/auth/v1/token?grant_type=password',{method:'POST',body:{email,password}});
 return {id:created.id,email,token:session.access_token};
}
const admin=await user('admin'), captain=await user('captain'), player=await user('player'), outsider=await user('outsider'), third=await user('third');
await req('/rest/v1/platform_admins',{method:'POST',key:serviceKey,token:serviceKey,body:{user_id:admin.id},prefer:'resolution=merge-duplicates'});
async function rpc(name,args,account) {
 return req('/rest/v1/rpc/'+name,{method:'POST',token:account.token,body:args});
}
await rpc('sports_admin_set_community_enabled',{p_enabled:true},admin);
const start=new Date(Date.now()+3*86400000).toISOString();
const competition=await rpc('sports_admin_create_competition',{
 p_title:tag+' League',p_description:'Disposable acceptance fixture',p_sport_type:'football',
 p_format:'league',p_city:'العبور',p_venue_name:'Test field',p_starts_at:start,p_ends_at:null,
 p_team_size:2,p_max_teams:2,p_open:true
},admin);
assert.ok(competition,'admin should create an open competition');
const browser=await chromium.launch({headless:true});
const errors=[];
async function login(page,account) {
 await page.locator('#email').fill(account.email);
 await page.locator('#password').fill(password);
 await page.locator('#loginForm button').click();
 await page.locator('#signedIn').waitFor({state:'visible',timeout:15000});
}
try {
 const adminContext=await browser.newContext({viewport:{width:390,height:844}});
 await adminContext.addInitScript(c=>{window.MAAREF_SUPABASE_CONFIG=c},{url:apiUrl,anonKey});
 const adminPage=await adminContext.newPage();
 adminPage.on('pageerror',e=>errors.push('admin: '+e.message));
 await adminPage.goto(base+'/sports-community.html',{waitUntil:'domcontentloaded'});
 await login(adminPage,admin);
 await adminPage.locator('#adminArea').waitFor({state:'visible',timeout:15000});
 await adminPage.locator('#communityState').getByText('الرياضة المجتمعية مفعّلة').waitFor({timeout:15000});
 await adminPage.locator('#competitions').getByText(tag+' League').waitFor({timeout:15000});

 const captainContext=await browser.newContext({viewport:{width:390,height:844}});
 await captainContext.addInitScript(c=>{window.MAAREF_SUPABASE_CONFIG=c},{url:apiUrl,anonKey});
 const captainPage=await captainContext.newPage();
 captainPage.on('pageerror',e=>errors.push('captain: '+e.message));
 await captainPage.goto(base+'/sports-community.html',{waitUntil:'domcontentloaded'});
 await login(captainPage,captain);
 await captainPage.locator('#competitions').getByText(tag+' League').waitFor({timeout:15000});
 captainPage.once('dialog',d=>d.accept(tag+' FC'));
 await captainPage.locator('#competitions [data-team]').first().click();
 await captainPage.locator('#teamPanel').getByText('قائمة الفريق').waitFor({timeout:15000});
 await captainPage.locator('#inviteLink').waitFor({state:'visible',timeout:15000});
 const invite=await captainPage.locator('#inviteLink').innerText();
 assert.ok(invite.includes('?join='),'team invitation link should contain a QR invite code');
 const inviteCode=new URL(invite).searchParams.get('join');
 assert.ok(inviteCode,'QR invitation code should be present');
 await captainPage.locator('#qrCanvas img').waitFor({state:'visible',timeout:10000});
  await captainPage.locator('#qrCanvas img').evaluate(img=>img.decode());

 const playerContext=await browser.newContext({viewport:{width:390,height:844}});
 await playerContext.addInitScript(c=>{window.MAAREF_SUPABASE_CONFIG=c},{url:apiUrl,anonKey});
 const playerPage=await playerContext.newPage();
 playerPage.on('pageerror',e=>errors.push('player: '+e.message));
 await playerPage.goto(base+'/sports-community.html?join='+encodeURIComponent(inviteCode),{waitUntil:'domcontentloaded'});
 await login(playerPage,player);
 await playerPage.locator('#message').getByText('تم انضمامك للفريق بنجاح',{exact:false}).waitFor({timeout:15000});
 await playerPage.locator('#teamPanel').getByText('قائمة الفريق').waitFor({timeout:15000});

 const teamRows=await req('/rest/v1/sports_teams?competition_id=eq.'+encodeURIComponent(competition)+'&select=id,name,captain_user_id,competition_id,invite_code',{key:serviceKey,token:serviceKey});
 console.log(JSON.stringify({communityDebug:{competition,competitionType:typeof competition,inviteCode,teamRows}},null,2));
 assert.equal(teamRows.length,1,'captain should create exactly one team for competition '+String(competition));
 const teamId=teamRows[0].id;
 const members=await req('/rest/v1/sports_team_members?team_id=eq.'+teamId+'&select=user_id,role',{key:serviceKey,token:serviceKey});
 assert.equal(members.length,2,'captain and invited player should be team members');
 assert.ok(members.some(m=>m.user_id===captain.id&&m.role==='captain'));
 assert.ok(members.some(m=>m.user_id===player.id&&m.role==='player'));

 let outsiderDenied=false;
 try { await rpc('sports_community_list_team',{p_team_id:teamId},outsider); }
 catch(e) { outsiderDenied=true; }
 assert.ok(outsiderDenied,'non-member must not read team roster');

 let duplicateDenied=false;
 try { await rpc('sports_team_join_by_qr',{p_invite_code:inviteCode},player); }
 catch(e) { duplicateDenied=true; }
 assert.ok(duplicateDenied,'duplicate membership must be rejected');

 let captainRemovalDenied=false;
 try { await rpc('sports_team_remove_member',{p_team_id:teamId,p_user_id:captain.id},captain); }
 catch(e) { captainRemovalDenied=true; }
 assert.ok(captainRemovalDenied,'captain must not remove themselves');

 const secondTeam=await rpc('sports_team_create',{p_competition_id:competition,p_team_name:tag+' United'},outsider);
 assert.ok(secondTeam?.[0]?.team_id,'second team should be created by another user');
 let thirdTeamDenied=false;
 try { await rpc('sports_team_create',{p_competition_id:competition,p_team_name:tag+' Third'},third); }
 catch(e) { thirdTeamDenied=true; }
 assert.ok(thirdTeamDenied,'competition max_teams must be enforced');

 const match=await rpc('sports_admin_create_match',{
  p_competition_id:competition,p_home_team_id:teamId,p_away_team_id:secondTeam[0].team_id,
  p_starts_at:start,p_venue_name:'Test field'
 },admin);
 await rpc('sports_admin_set_match_result',{p_match_id:match,p_status:'completed',p_home_score:2,p_away_score:1},admin);
 const standings=await rpc('sports_community_standings',{p_competition_id:competition},captain);
 assert.equal(standings.length,2,'standings should include both teams');
 assert.equal(standings[0].team_id,teamId,'winner should rank first');
 assert.equal(Number(standings[0].points),3,'winner should receive three points');
 assert.equal(Number(standings[1].points),0,'loser should receive zero points');
 const scheduledNotices=await req('/rest/v1/maaref_notifications?event_key=eq.sports_match_scheduled_'+match+'&select=id,user_id',{token:captain.token});
 assert.ok(scheduledNotices.some(n=>n.user_id===captain.id),'captain should receive match schedule notification');
 const playerSchedule=await req('/rest/v1/maaref_notifications?event_key=eq.sports_match_scheduled_'+match+'&select=id,user_id',{token:player.token});
 assert.ok(playerSchedule.some(n=>n.user_id===player.id),'player should receive match schedule notification');
 const resultNotices=await req('/rest/v1/maaref_notifications?event_key=like.sports_match_result_'+match+'_*&select=id,user_id',{token:captain.token});
 assert.ok(resultNotices.some(n=>n.user_id===captain.id),'captain should receive match result notification');
 const playerResults=await req('/rest/v1/maaref_notifications?event_key=like.sports_match_result_'+match+'_*&select=id,user_id',{token:player.token});
 assert.ok(playerResults.some(n=>n.user_id===player.id),'player should receive match result notification');
 await rpc('sports_team_remove_member',{p_team_id:teamId,p_user_id:player.id},captain);
 const afterRemoval=await req('/rest/v1/sports_team_members?team_id=eq.'+teamId+'&select=user_id',{key:serviceKey,token:serviceKey});
 assert.equal(afterRemoval.length,1,'captain should be able to remove a player');

 const outsiderContext=await browser.newContext({viewport:{width:390,height:844}});
 await outsiderContext.addInitScript(c=>{window.MAAREF_SUPABASE_CONFIG=c},{url:apiUrl,anonKey});
 const outsiderPage=await outsiderContext.newPage();
 await outsiderPage.goto(base+'/sports-community.html',{waitUntil:'domcontentloaded'});
 await login(outsiderPage,outsider);
 await outsiderPage.locator('#adminArea').waitFor({state:'hidden'});
 await rpc('sports_admin_set_community_enabled',{p_enabled:false},admin);
 let disabledDenied=false;
 try { await rpc('sports_community_list_competitions',{p_city:null,p_sport:null},captain); }
 catch(e) { disabledDenied=true; }
 assert.ok(disabledDenied,'community RPC must fail closed when feature is disabled');
 assert.deepEqual(errors,[],'browser runtime errors: '+errors.join('; '));
 console.log(JSON.stringify({result:'PASS',mode:'disposable-local-only',competition,teamId,inviteQr:'PASS',rosterIsolation:'PASS',duplicateMembership:'PASS',captainSelfRemoval:'BLOCKED',teamCapacity:'PASS',matchResult:'PASS',standings:'PASS',matchNotifications:'PASS',captainRemoval:'PASS',nonAdminPanel:'HIDDEN',featureGate:'PASS',browserErrors:errors.length},null,2));
} finally { await browser.close(); }
