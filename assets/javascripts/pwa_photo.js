// Shrinks phone photos before they upload: a phone photo is 3-12 MB, which is slow on shop wifi and can pass
// Redmine's attachment size limit. Shrinking also drops the photo's location, since only the pixels are kept.
// Loaded on every page so other plugins can use it too:
//   RedminePwa.shrinkPhoto(file)               -> Promise of a File, using the plugin's photo settings
//   RedminePwa.shrink(file, maxEdge, quality)  -> the same with your own size and JPEG quality (percent)
(function () {
  'use strict';

  var config = window.RedminePwa = window.RedminePwa || {};

  function loadImage(file) {
    return new Promise(function (resolve, reject) {
      var url = URL.createObjectURL(file);
      var img = new Image();
      img.onload = function () { resolve({ img: img, url: url }); };
      img.onerror = function () { URL.revokeObjectURL(url); reject(new Error('decode')); };
      img.src = url;
    });
  }

  // A smaller JPEG copy of a photo, or the file itself when it's not a photo, is already small, or can't be read
  // (e.g. HEIC on Android). Browsers turn the photo the right way up (EXIF orientation) when drawing it.
  function shrink(file, maxEdge, quality) {
    var photo = /^image\/(jpeg|png|webp|heic|heif)$/i.test(file.type);
    if (!photo) return Promise.resolve(file);
    // Screenshots stay sharp PNGs unless they're big
    if (/png/i.test(file.type) && file.size < 1572864) return Promise.resolve(file);
    return loadImage(file).then(function (loaded) {
      var img = loaded.img;
      var scale = Math.min(1, maxEdge / Math.max(img.naturalWidth, img.naturalHeight));
      if (scale === 1 && /jpeg/i.test(file.type) && file.size < 1048576) {
        URL.revokeObjectURL(loaded.url);
        return file;
      }
      var canvas = document.createElement('canvas');
      canvas.width = Math.round(img.naturalWidth * scale);
      canvas.height = Math.round(img.naturalHeight * scale);
      var ctx = canvas.getContext('2d');
      ctx.fillStyle = '#ffffff'; // transparent PNGs get a white backing, not black
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
      URL.revokeObjectURL(loaded.url);
      return new Promise(function (resolve) {
        canvas.toBlob(function (blob) {
          if (!blob || blob.size >= file.size) return resolve(file);
          var name = (file.name || 'photo').replace(/\.[^.]+$/, '') + '.jpg';
          resolve(new File([blob], name, { type: 'image/jpeg', lastModified: file.lastModified || Date.now() }));
        }, 'image/jpeg', quality / 100);
      });
    }).catch(function () { return file; });
  }

  config.shrink = shrink;
  config.shrinkPhoto = function (file) {
    var photo = config.photo || {};
    return shrink(file, photo.maxEdge || 2048, photo.quality || 82);
  };
})();
