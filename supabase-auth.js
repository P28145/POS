(() => {
  const config = window.POS_SUPABASE_CONFIG;

  if (!config?.url || !config?.publishableKey) {
    window.POS_SUPABASE_CONFIG_ERROR =
      "Add your Supabase project URL and publishable key to supabase-config.js.";
    return;
  }

  let projectUrl;
  try {
    projectUrl = new URL(config.url);
  } catch {
    window.POS_SUPABASE_CONFIG_ERROR = "The Supabase project URL is invalid.";
    return;
  }

  const isLocalProject = ["localhost", "127.0.0.1"].includes(projectUrl.hostname);
  if (projectUrl.protocol !== "https:" && !(isLocalProject && projectUrl.protocol === "http:")) {
    window.POS_SUPABASE_CONFIG_ERROR = "Use an HTTPS Supabase project URL.";
    return;
  }

  const key = config.publishableKey;
  if (/^sb_secret_/i.test(key)) {
    window.POS_SUPABASE_CONFIG_ERROR =
      "A secret key cannot be used in the browser. Use the Supabase publishable key.";
    return;
  }

  const jwtPayload = key.split(".")[1];
  if (jwtPayload) {
    try {
      const payload = JSON.parse(atob(jwtPayload.replace(/-/g, "+").replace(/_/g, "/")));
      if (payload.role === "service_role") {
        window.POS_SUPABASE_CONFIG_ERROR =
          "A service_role key cannot be used in the browser. Use the Supabase publishable key.";
        return;
      }
    } catch {
      window.POS_SUPABASE_CONFIG_ERROR = "The Supabase publishable key is invalid.";
      return;
    }
  }

  if (!window.supabase?.createClient) {
    window.POS_SUPABASE_CONFIG_ERROR = "The Supabase authentication library did not load.";
    return;
  }

  window.POS_SUPABASE_CLIENT = window.supabase.createClient(projectUrl.origin, key, {
    auth: {
      autoRefreshToken: true,
      detectSessionInUrl: true,
      flowType: "pkce",
      persistSession: true,
      storage: window.sessionStorage
    }
  });
})();
