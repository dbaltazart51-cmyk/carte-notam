'use strict';
// Garde l'application, le dernier fichier du jour et la carte deja vue pour un usage sans reseau.
// Le reseau passe toujours en premier pour les donnees ; la page signale elle-meme un fichier perime.
const APP = 'app-1', TUILES = 'tuiles-1', MAX = 1500;
const BASE = ['./', 'sup.js', 'manifest.webmanifest', 'icone-192.png',
  'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css', 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js'];
self.addEventListener('install', e => e.waitUntil(caches.open(APP).then(c => c.addAll(BASE)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(l => Promise.all(l.filter(k => k !== APP && k !== TUILES).map(k => caches.delete(k)))).then(() => self.clients.claim())));
async function tuile(req) {
  const c = await caches.open(TUILES), t = await c.match(req);
  if (t) return t;
  const r = await fetch(req);
  if (r.ok) { await c.put(req, r.clone()); const k = await c.keys(); if (k.length > MAX) await Promise.all(k.slice(0, 100).map(x => c.delete(x))); }
  return r;
}
async function reseau(req) {
  const c = await caches.open(APP);
  try { const r = await fetch(req); if (r.ok) await c.put(req, r.clone()); return r; }
  catch (err) { const t = await c.match(req, { ignoreSearch: true }); if (t) return t; throw err; }
}
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET') return;
  if (u.hostname === 'data.geopf.fr' && /wmts/.test(u.pathname)) {
    // Memes images demandees avec CORS, pour pouvoir les garder sans gonfler le stockage
    e.respondWith(tuile(new Request(e.request.url, { mode: 'cors', credentials: 'omit' })));
  } else if (u.origin === location.origin || u.hostname === 'unpkg.com') e.respondWith(reseau(e.request));
});