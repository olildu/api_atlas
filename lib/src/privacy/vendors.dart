/// Who runs a host, by domain suffix. A suffix matches the domain itself and
/// every subdomain, and the longest matching suffix wins, so
/// `graph.facebook.com` can be told apart from `facebook.com`.
///
/// To add a vendor, add its domains here. Only list domains that belong to
/// one vendor; a shared CDN or hosting domain would mislabel every app on it.
const vendorDomains = <String, String>{
  // Google and Firebase
  'googleapis.com': 'Google (Firebase)',
  'firebaseio.com': 'Google (Firebase)',
  'app-measurement.com': 'Google (Firebase)',
  'crashlytics.com': 'Google (Firebase)',
  'gstatic.com': 'Google',
  'google-analytics.com': 'Google',
  'googletagmanager.com': 'Google',
  'doubleclick.net': 'Google',
  'google.com': 'Google',
  'youtube.com': 'Google',
  // Analytics and attribution
  'mixpanel.com': 'Mixpanel',
  'segment.io': 'Segment',
  'segment.com': 'Segment',
  'amplitude.com': 'Amplitude',
  'appsflyer.com': 'AppsFlyer',
  'appsflyersdk.com': 'AppsFlyer',
  'branch.io': 'Branch',
  'app.link': 'Branch',
  'adjust.com': 'Adjust',
  'posthog.com': 'PostHog',
  'clevertap.com': 'CleverTap',
  'braze.com': 'Braze',
  'graph.facebook.com': 'Meta (Graph API)',
  'facebook.com': 'Meta',
  'facebook.net': 'Meta',
  'instagram.com': 'Meta',
  // Crash reporting and monitoring
  'sentry.io': 'Sentry',
  'bugsnag.com': 'Bugsnag',
  'datadoghq.com': 'Datadog',
  'datadoghq.eu': 'Datadog',
  'newrelic.com': 'New Relic',
  // Payments and subscriptions
  'stripe.com': 'Stripe',
  'chargebee.com': 'Chargebee',
  'revenuecat.com': 'RevenueCat',
  'paypal.com': 'PayPal',
  'razorpay.com': 'Razorpay',
  // Messaging, support and push
  'intercom.io': 'Intercom',
  'intercom.com': 'Intercom',
  'zendesk.com': 'Zendesk',
  'zdassets.com': 'Zendesk',
  'onesignal.com': 'OneSignal',
  'twilio.com': 'Twilio',
  'sendgrid.com': 'Twilio (SendGrid)',
  'slack.com': 'Slack',
  // Auth, data and search
  'auth0.com': 'Auth0',
  'supabase.co': 'Supabase',
  'supabase.com': 'Supabase',
  'algolia.net': 'Algolia',
  'algolianet.com': 'Algolia',
  'algolia.io': 'Algolia',
  // Network utilities
  'cloudflare.com': 'Cloudflare',
  'ipify.org': 'ipify',
  'ipapi.co': 'ipapi',
  'ipinfo.io': 'IPinfo',
};

/// Who runs the backend each SDK client reaches. Its calls are always third
/// party: the data goes to the vendor, whoever owns the project.
const sdkClientVendors = <String, String>{
  'supabase': 'Supabase',
  'firestore': 'Google (Firebase)',
  'functions': 'Google (Firebase)',
};

/// A package known to collect data, and what it usually collects. The
/// categories follow the wording of the store forms loosely; check each
/// vendor's own disclosure for the exact list.
class KnownSdk {
  const KnownSdk(this.vendor, this.collects);

  /// Who receives the data, or null for a plugin that only reads it on the
  /// device and hands it to the app.
  final String? vendor;

  final List<String> collects;
}

/// Data-collecting packages by pub name. To add one, add its name here.
const knownSdks = <String, KnownSdk>{
  // Google and Firebase
  'firebase_analytics': KnownSdk('Google (Firebase)', [
    'app interactions',
    'device or other IDs',
    'approximate location',
  ]),
  'firebase_crashlytics': KnownSdk('Google (Firebase)', ['crash logs', 'diagnostics', 'device or other IDs']),
  'firebase_messaging': KnownSdk('Google (Firebase)', ['device or other IDs (push token)']),
  'firebase_performance': KnownSdk('Google (Firebase)', ['performance diagnostics', 'device or other IDs']),
  'firebase_auth': KnownSdk('Google (Firebase)', ['user IDs', 'email address', 'phone number']),
  'firebase_in_app_messaging': KnownSdk('Google (Firebase)', ['app interactions', 'device or other IDs']),
  'firebase_dynamic_links': KnownSdk('Google (Firebase)', ['app interactions', 'device or other IDs']),
  'google_mobile_ads': KnownSdk('Google', [
    'advertising ID',
    'app interactions',
    'approximate location',
    'diagnostics',
  ]),
  'google_sign_in': KnownSdk('Google', ['name', 'email address', 'user IDs']),
  'sign_in_with_apple': KnownSdk('Apple', ['name', 'email address', 'user IDs']),
  // Analytics and attribution
  'mixpanel_flutter': KnownSdk('Mixpanel', ['app interactions', 'device or other IDs']),
  'amplitude_flutter': KnownSdk('Amplitude', ['app interactions', 'device or other IDs']),
  'segment_analytics': KnownSdk('Segment', ['app interactions', 'device or other IDs']),
  'posthog_flutter': KnownSdk('PostHog', ['app interactions', 'device or other IDs']),
  'clevertap_plugin': KnownSdk('CleverTap', ['app interactions', 'device or other IDs', 'push token']),
  'braze_plugin': KnownSdk('Braze', ['app interactions', 'device or other IDs', 'push token']),
  'appsflyer_sdk': KnownSdk('AppsFlyer', ['advertising ID', 'install attribution', 'device or other IDs']),
  'adjust_sdk': KnownSdk('Adjust', ['advertising ID', 'install attribution', 'device or other IDs']),
  'branch_sdk': KnownSdk('Branch', ['advertising ID', 'install attribution', 'device or other IDs']),
  'flutter_branch_sdk': KnownSdk('Branch', ['advertising ID', 'install attribution', 'device or other IDs']),
  'facebook_app_events': KnownSdk('Meta', ['app interactions', 'advertising ID', 'device or other IDs']),
  'flutter_facebook_auth': KnownSdk('Meta', ['name', 'email address', 'user IDs']),
  'applovin_max': KnownSdk('AppLovin', ['advertising ID', 'app interactions', 'diagnostics']),
  // Crash reporting and monitoring
  'sentry_flutter': KnownSdk('Sentry', ['crash logs', 'diagnostics', 'device or other IDs']),
  'sentry': KnownSdk('Sentry', ['crash logs', 'diagnostics']),
  'bugsnag_flutter': KnownSdk('Bugsnag', ['crash logs', 'diagnostics', 'device or other IDs']),
  'datadog_flutter_plugin': KnownSdk('Datadog', ['crash logs', 'diagnostics', 'app interactions']),
  // Payments and subscriptions
  'purchases_flutter': KnownSdk('RevenueCat', ['purchase history', 'user IDs']),
  'flutter_stripe': KnownSdk('Stripe', ['payment info', 'name', 'email address']),
  'in_app_purchase': KnownSdk('Google Play / App Store', ['purchase history']),
  // Messaging, support and push
  'onesignal_flutter': KnownSdk('OneSignal', ['device or other IDs (push token)', 'app interactions']),
  'intercom_flutter': KnownSdk('Intercom', ['name', 'email address', 'user IDs', 'support messages']),
  'zendesk_messaging': KnownSdk('Zendesk', ['user IDs', 'support messages']),
  // Auth, data and search
  'auth0_flutter': KnownSdk('Auth0', ['user IDs', 'email address']),
  'supabase_flutter': KnownSdk('Supabase', ['user IDs', 'email address']),
  'algolia_helper_flutter': KnownSdk('Algolia', ['search history']),
  // On-device data the app can read and send on
  'geolocator': KnownSdk(null, ['precise location']),
  'location': KnownSdk(null, ['precise location']),
  'contacts_service': KnownSdk(null, ['contacts']),
  'flutter_contacts': KnownSdk(null, ['contacts']),
  'device_info_plus': KnownSdk(null, ['device info (model, OS version, device IDs)']),
  'advertising_id': KnownSdk(null, ['advertising ID']),
  'image_picker': KnownSdk(null, ['photos and videos']),
  'camera': KnownSdk(null, ['photos and videos']),
  'photo_manager': KnownSdk(null, ['photos and videos']),
  'file_picker': KnownSdk(null, ['files and docs']),
  'record': KnownSdk(null, ['audio recordings']),
  'health': KnownSdk(null, ['health and fitness']),
};
