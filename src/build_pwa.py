import re,sys,json,hashlib
src=open('app/kharcha.html').read()
src=src.replace('https://cdnjs.cloudflare.com/ajax/libs/xlsx/0.18.5/xlsx.full.min.js','xlsx.full.min.js')
title_end=src.index('</title>')+len('</title>')
head_extra='''
<meta name="theme-color" content="#0F5B4C" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#16201D" media="(prefers-color-scheme: dark)">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="Kharcha Book">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="format-detection" content="telephone=no,date=no,address=no,email=no">
<meta name="description" content="Personal expense tracker in rupees">
<link rel="manifest" href="manifest.webmanifest">
<link rel="icon" type="image/png" href="favicon.png">
<link rel="apple-touch-icon" href="apple-touch-icon.png">
<script>window.__PWA=true;window.__GCLIENT="866066400886-e6tktbbc1o02m5782hld7vr7q7sh58qg.apps.googleusercontent.com";window.__GREDIR=true;</script>'''
reset='<style>:root{padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px);color-scheme:light}body{margin:0;font:14px system-ui,sans-serif}img{max-width:100%}[hidden]{display:none!important}</style>'
body=src[:title_end]+head_extra+src[title_end:]
ver=hashlib.sha1(body.encode()).hexdigest()[:10]
sw_reg='''<script>if("serviceWorker" in navigator){addEventListener("load",()=>navigator.serviceWorker.register("sw.js").catch(()=>{}))}</script>'''
html='<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="kb-build" content="'+ver+'"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">'+reset+body.replace('<header class="top">','</head><body><header class="top">',1)+sw_reg+'</body></html>'
# move <title>..style to head: everything before <header is head content already (title, meta, link, style)
open('pwa/index.html','w').write(html)
manifest={"name":"Kharcha Book","short_name":"Kharcha Book","description":"Personal expense tracker in rupees","id":"./","start_url":"./?source=pwa","scope":"./","display":"standalone","orientation":"portrait","background_color":"#F3F5F2","theme_color":"#0F5B4C","lang":"en-IN","categories":["finance","productivity"],"share_target":{"action":"./","method":"POST","enctype":"multipart/form-data","params":{"title":"title","text":"text","url":"url","files":[{"name":"image","accept":["image/*"]}]}},
 "icons":[{"src":"icon-192.png","sizes":"192x192","type":"image/png","purpose":"any"},{"src":"icon-512.png","sizes":"512x512","type":"image/png","purpose":"any"},{"src":"icon-maskable-512.png","sizes":"512x512","type":"image/png","purpose":"maskable"}],
 "shortcuts":[{"name":"Quick add by voice","short_name":"Quick add","url":"./?action=quick","icons":[{"src":"sc-quick.png","sizes":"192x192","type":"image/png"}]},{"name":"Add expense","short_name":"Add expense","url":"./?action=add","icons":[{"src":"sc-add.png","sizes":"192x192","type":"image/png"}]},{"name":"Add income","short_name":"Add income","url":"./?action=income","icons":[{"src":"sc-income.png","sizes":"192x192","type":"image/png"}]},{"name":"Udhaar","short_name":"Udhaar","url":"./?action=udhaar","icons":[{"src":"sc-udhaar.png","sizes":"192x192","type":"image/png"}]}]}
json.dump(manifest,open('pwa/manifest.webmanifest','w'),indent=1)
sw='''const C="kb-%s";const ASSETS=["./","index.html","manifest.webmanifest","xlsx.full.min.js","anthropic-sdk.mjs","icon-192.png","icon-512.png","icon-maskable-512.png","favicon.png","apple-touch-icon.png","sc-quick.png","sc-add.png","sc-income.png","sc-udhaar.png"];
const B=C.slice(3),isNew=t=>t.indexOf('name="kb-build" content="'+B+'"')>0,htm=t=>new Response(t,{headers:{"content-type":"text/html; charset=utf-8"}});
/* the page is fetched by a URL no cache has seen, and kept only if it is this very build, so a stale copy can never get stuck */
self.addEventListener("install",e=>{e.waitUntil(caches.open(C).then(c=>Promise.all([c.addAll(ASSETS.filter(u=>u!=="index.html").map(u=>new Request(u,{cache:"reload"}))),
 fetch("index.html?b="+B,{cache:"reload"}).then(r=>r.ok?r.text():Promise.reject(new Error("page"))).then(t=>{if(!isNew(t))throw new Error("stale page");return c.put("index.html",htm(t))})])).then(()=>self.skipWaiting()))});
self.addEventListener("activate",e=>{e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x!==C&&x!=="kb-share"&&!x.startsWith("kb-ocr")&&!x.endsWith("-fonts")).map(x=>caches.delete(x)))).then(()=>self.clients.claim()))});
self.addEventListener("message",e=>{if(e.data&&e.data.kbSkip)self.skipWaiting()});
self.addEventListener("push",e=>{let d={};try{d=e.data?e.data.json():{}}catch(x){d={body:e.data?e.data.text():""}}
 const tell=d.kbPlan?self.clients.matchAll({type:"window",includeUncontrolled:true}).then(l=>l.forEach(c=>{try{c.postMessage({kbPlan:1})}catch(x){}})):Promise.resolve();
 e.waitUntil(Promise.all([tell,self.registration.showNotification(d.title||"Kharcha Book",{body:d.body||"",icon:"icon-192.png",badge:"icon-192.png",tag:d.tag||"kb-push",renotify:true,data:{url:d.url||"./"}})]))});
self.addEventListener("notificationclick",e=>{e.notification.close();const u=new URL((e.notification.data&&e.notification.data.url)||"./",self.registration.scope).href;
 e.waitUntil(self.clients.matchAll({type:"window",includeUncontrolled:true}).then(l=>{for(const c of l){if("focus" in c){try{c.postMessage({kbNav:new URL(u).hash.slice(1)})}catch(x){}return c.focus()}}return self.clients.openWindow(u)}))});
self.addEventListener("fetch",e=>{const r=e.request;
 if(r.method==="POST"&&new URL(r.url).pathname===new URL("./",self.registration.scope).pathname){e.respondWith((async()=>{const f=await r.formData();const img=f.getAll("image").find(x=>x&&x.size);
   if(img){const c=await caches.open("kb-share");await c.put("shared-image",new Response(img,{headers:{"content-type":img.type||"image/jpeg"}}));return Response.redirect(new URL("./?shared=image",self.registration.scope).href,303)}
   const p=new URLSearchParams();["title","text","url"].forEach(k=>{const v=f.get(k);if(v)p.set(k,v)});return Response.redirect(new URL("./?"+p.toString(),self.registration.scope).href,303)})());return}
 if(r.method!=="GET")return;const u=new URL(r.url);
 if(r.mode==="navigate"){/* open instantly from the cache; fetch the page in the background for next time (a slow mobile network no longer delays opening) */
  e.respondWith(caches.open(C).then(c=>c.match("index.html").then(m=>{const net=fetch(r.url,{cache:"no-cache",credentials:"same-origin"}).then(res=>{if(res&&res.ok&&res.type==="basic")res.clone().text().then(t=>{if(isNew(t))return c.put("index.html",htm(t))}).catch(()=>{});return res});if(m){e.waitUntil(net.catch(()=>{}));return m}return net.catch(()=>caches.match("index.html"))})));return}
 if(u.origin===location.origin&&u.pathname.includes("/ocr/")){e.respondWith(caches.open("kb-ocr-1").then(c=>c.match(r).then(m=>m||fetch(r).then(res=>{if(res.ok)c.put(r,res.clone());return res}))));return}
 if(u.origin===location.origin&&u.searchParams.has("kbfresh"))return;
 if(u.origin===location.origin){e.respondWith(caches.match(r,{ignoreSearch:true}).then(m=>m||fetch(r)));return}
 if(u.hostname.endsWith("fonts.googleapis.com")||u.hostname.endsWith("fonts.gstatic.com")){e.respondWith(caches.open(C+"-fonts").then(c=>c.match(r).then(m=>m||fetch(r).then(res=>{c.put(r,res.clone());return res}))))}
});'''%ver
open('pwa/sw.js','w').write(sw)
print('built',ver,len(html))
