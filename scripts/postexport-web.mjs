// Run after `expo export --platform web` (the "build:web" script does both).
// The single-page web export does not use a custom HTML template, so this adds the tags that make
// "Add to Home Screen" on an iPhone open DocDekat like an app: full screen, teal status bar, own icon and name.
import { readFileSync, writeFileSync } from 'node:fs';

const file = new URL('../dist/index.html', import.meta.url);
let html = readFileSync(file, 'utf8');

// viewport-fit=cover lets the page use the whole screen on notched iPhones (the app handles safe areas itself)
html = html.replace(/<meta name="viewport"[^>]*>/, '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover" />');

const tags = `
    <meta name="description" content="Talk to a doctor near you. Prototype with sample data only." />
    <meta name="theme-color" content="#0F766E" />
    <meta name="apple-mobile-web-app-capable" content="yes" />
    <meta name="mobile-web-app-capable" content="yes" />
    <meta name="apple-mobile-web-app-title" content="DocDekat" />
    <meta name="apple-mobile-web-app-status-bar-style" content="default" />
    <link rel="manifest" href="/manifest.json" />
    <link rel="apple-touch-icon" href="/apple-touch-icon.png" />`;

if (!html.includes('apple-touch-icon')) html = html.replace('</title>', '</title>' + tags);
if (!html.includes('rel="apple-touch-icon"')) throw new Error('Could not add the home-screen tags to dist/index.html');

writeFileSync(file, html);
console.log('dist/index.html: home-screen tags added');
