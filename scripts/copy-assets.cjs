const fs = require('node:fs');
fs.mkdirSync('dist/src/renderer',{recursive:true});
for (const name of ['index.html','reminder.html','styles.css']) fs.copyFileSync('src/renderer/'+name,'dist/src/renderer/'+name);
fs.cpSync('assets','dist/assets',{recursive:true});
