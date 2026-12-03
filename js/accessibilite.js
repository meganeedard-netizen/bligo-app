// BliGO - taille du texte et police Luciole au choix (03/12/2026).
// Chargé dans le <head> de chaque page (appli et logiciel agents), avant
// l'affichage : les classes sont posées tout de suite, sans « saut » du texte.
// Rien ne change pour ceux qui ne touchent à rien : c'est une option.
// Appli : le choix reste sur le téléphone. Logiciel : chaque agent a son
// propre réglage sur le poste (clé par compte), même sur un poste partagé.
(function () {
  var BASE = 'bligo_accessibilite';
  var userKey = null; // clé du compte agent, posée par setUser()
  var TAILLES = ['normal', 'grand', 'tres-grand'];
  var POLICES = ['standard', 'luciole'];

  function read(key) {
    try { return JSON.parse(localStorage.getItem(key) || 'null'); } catch (e) { return null; }
  }
  function clean(v) {
    v = v || {};
    return {
      texte: TAILLES.indexOf(v.texte) >= 0 ? v.texte : 'normal',
      police: POLICES.indexOf(v.police) >= 0 ? v.police : 'standard',
    };
  }
  function apply(v) {
    var html = document.documentElement;
    html.classList.toggle('texte-grand', v.texte === 'grand');
    html.classList.toggle('texte-tres-grand', v.texte === 'tres-grand');
    html.classList.toggle('police-luciole', v.police === 'luciole');
  }
  function get() {
    return clean(read(userKey || BASE));
  }
  function save(v) {
    try {
      if (userKey) localStorage.setItem(userKey, JSON.stringify(v));
      // Dernier réglage utilisé sur cet appareil : appliqué dès l'ouverture,
      // avant de savoir quel agent se connecte.
      localStorage.setItem(BASE, JSON.stringify(v));
    } catch (e) { /* stockage indisponible : choix pour cette page seulement */ }
  }

  window.bligoAccessibilite = {
    get: get,
    set: function (changes) {
      var v = get();
      for (var k in changes) v[k] = changes[k];
      v = clean(v);
      save(v);
      apply(v);
      return v;
    },
    // Logiciel agents : après la connexion, reprendre le réglage de CET agent
    // (un collègue sur le même poste ne garde pas le sien).
    setUser: function (id) {
      userKey = id ? BASE + '_' + id : null;
      var v = clean(read(userKey));
      try { localStorage.setItem(BASE, JSON.stringify(v)); } catch (e) { /* rien */ }
      apply(v);
      return v;
    },
  };

  apply(get());
})();
