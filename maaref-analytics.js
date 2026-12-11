(function (window, document) {
  'use strict';

  var config = window.MAAREF_ANALYTICS_CONFIG || {};
  var token = typeof config.token === 'string' ? config.token.trim() : '';
  var apiHost = typeof config.apiHost === 'string' ? config.apiHost.replace(/\/$/, '') : '';
  var pageName = (window.location.pathname.split('/').pop() || 'index.html').toLowerCase();
  var roleByPage = {
    'index.html': 'home',
    'app.html': 'mobile_app',
    'customer.html': 'customer',
    'provider.html': 'provider',
    'courier.html': 'courier',
    'admin.html': 'admin'
  };
  var appRole = roleByPage[pageName] || 'platform';
  var environment = config.environment || 'local';
  var allowedEvents = {
    maaref_login_succeeded: true,
    maaref_signup_succeeded: true,
    maaref_logout: true
  };

  function noOp() {}
  var analytics = {
    capture: noOp,
    identify: noOp,
    reset: noOp
  };

  window.MaarefAnalytics = analytics;

  if (!token || !/^https:\/\/[a-z0-9.-]+$/i.test(apiHost)) return;

  var posthog = window.posthog = window.posthog || [];
  if (!posthog.__SV) {
    posthog._i = [];
    posthog.init = function (projectToken, options, instanceName) {
      function queueMethod(instance, method) {
        instance[method] = function () {
          instance.push([method].concat(Array.prototype.slice.call(arguments, 0)));
        };
      }

      var script = document.createElement('script');
      script.type = 'text/javascript';
      script.crossOrigin = 'anonymous';
      script.async = true;
      script.src = options.api_host.replace('.i.posthog.com', '-assets.i.posthog.com') + '/static/array.js';
      var firstScript = document.getElementsByTagName('script')[0];
      if (firstScript && firstScript.parentNode) firstScript.parentNode.insertBefore(script, firstScript);
      else (document.head || document.documentElement).appendChild(script);

      var instance = posthog;
      if (typeof instanceName !== 'undefined') instance = posthog[instanceName] = [];
      instance.people = instance.people || [];
      instance.toString = function (noStub) {
        var label = 'posthog' + (instanceName ? '.' + instanceName : '');
        return noStub ? label : label + ' (stub)';
      };
      instance.people.toString = function () { return instance.toString(1) + '.people (stub)'; };
      ['init', 'capture', 'identify', 'reset'].forEach(function (method) {
        queueMethod(instance, method);
      });
      posthog._i.push([projectToken, options, instanceName]);
    };
    posthog.__SV = 1;
  }

  posthog.init(token, {
    api_host: apiHost,
    defaults: '2026-08-30',
    autocapture: false,
    capture_pageview: false,
    capture_pageleave: false,
    disable_session_recording: true,
    disable_surveys: true,
    disable_conversations: true,
    disable_product_tours: true,
    disable_web_experiments: true,
    save_campaign_params: false,
    save_referrer: false,
    persistence: 'localStorage',
    person_profiles: 'identified_only',
    loaded: function (client) {
      client.capture('maaref_page_view', {
        app_role: appRole,
        app_environment: environment,
        page_name: pageName
      });
    }
  });

  analytics.capture = function (eventName) {
    if (!allowedEvents[eventName]) return;
    posthog.capture(eventName, {
      app_role: appRole,
      app_environment: environment
    });
  };

  analytics.identify = function (user) {
    var id = user && typeof user.id === 'string' ? user.id : '';
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) return;
    posthog.identify(id, {
      app_role: appRole,
      app_environment: environment
    });
  };

  analytics.reset = function () {
    posthog.reset();
  };
})(window, document);
