// Sample package, used by the tests only. In the Kosmos format. Searches public domain and freely shared films at the Internet Archive.
module.exports.providerPackage = (function () {
  var meta = { name: 'Internet Archive', sourceTypes: ['5'], languages: ['en'], movie: true, episode: false, season: false, anime: false };
  function search(movie) {
    var http = env.http.create();
    var title = movie.titles.main.title.replace(/["\\]/g, ' ');
    return http.get('https://archive.org/advancedsearch.php', { params: {
      q: 'title:("' + title + '") AND mediatype:movies AND collection:feature_films', 'fl[]': 'identifier', rows: 5, output: 'json'
    } }).then(function (r) {
      return Promise.all(r.data.response.docs.map(function (d) {
        return http.get('https://archive.org/metadata/' + d.identifier).then(function (m) {
          return (m.data.files || []).filter(function (f) { return /\.mp4$/i.test(f.name); }).map(function (f) {
            return { url: 'https://archive.org/download/' + d.identifier + '/' + f.name.split('/').map(encodeURIComponent).join('/'),
              name: f.name, sizeInBytes: Number(f.size) || undefined, height: Number(f.height) || undefined, host: 'archive.org', resolved: true };
          });
        }, function (e) { console.warn(d.identifier + ': ' + e.message); return []; });
      }));
    }).then(function (lists) { return [].concat.apply([], lists); });
  }
  return {
    createProviderMetadata: function () { return Promise.resolve([meta]); },
    createProvider: function () { return Promise.resolve({ searchMovie: search, searchEpisode: function () { return Promise.resolve([]); }, searchSeason: function () { return Promise.resolve([]); } }); }
  };
})();
