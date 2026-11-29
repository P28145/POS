(() => {
  const client = window.POS_SUPABASE_CLIENT;
  const page = document.body.dataset.authPage
    || (document.getElementById("pos-workspace") ? "pos" : "");
  const storeMemberships = userId => client
    .from("store_memberships")
    .select("store_id, role")
    .eq("user_id", userId)
    .limit(2);
  const allowedWorkspaceHashes = new Set([
    "#pos-workspace",
    "#dashboard-view",
    "#inventory-view",
    "#balance-sheet-view"
  ]);
  const safeWorkspaceHash = hash => allowedWorkspaceHashes.has(hash) ? hash : "";
  const redirectToPos = () => {
    const requestedView = new URLSearchParams(window.location.search).get("view");
    const requestedHash = safeWorkspaceHash(requestedView ? `#${requestedView}` : "");
    window.location.replace(`pos.html${requestedHash}`);
  };
  const redirectToLogin = () => {
    const requestedHash = safeWorkspaceHash(window.location.hash);
    const requestedView = requestedHash ? `?view=${encodeURIComponent(requestedHash.slice(1))}` : "";
    window.location.replace(`login.html${requestedView}`);
  };

  const showLoginMessage = (message, isError = true) => {
    const status = document.getElementById("auth-status");
    if (!status) return;
    status.textContent = message;
    status.dataset.error = String(isError);
    status.hidden = !message;
  };

  const isSingleStoreMember = async userId => {
    const { data, error } = await storeMemberships(userId);
    if (error) throw error;
    return data?.length === 1 ? data[0] : null;
  };

  if (page === "login") {
    const form = document.getElementById("login-form");
    const submitButton = document.getElementById("login-submit");
    const configStatus = document.getElementById("setup-status");
    const emailInput = document.getElementById("email");
    const passwordInput = document.getElementById("password");
    const passwordToggle = document.getElementById("password-toggle");

    if (!client) {
      configStatus.hidden = false;
      configStatus.textContent = window.POS_SUPABASE_CONFIG_ERROR
        || "Supabase authentication could not be initialized.";
      form.querySelectorAll("input, button").forEach(control => {
        control.disabled = true;
      });
      return;
    }

    passwordToggle.addEventListener("click", () => {
      const shouldShow = passwordInput.type === "password";
      passwordInput.type = shouldShow ? "text" : "password";
      passwordToggle.setAttribute("aria-pressed", String(shouldShow));
      passwordToggle.textContent = shouldShow ? "Hide" : "Show";
    });

    form.addEventListener("submit", async event => {
      event.preventDefault();
      if (!form.reportValidity()) return;

      submitButton.disabled = true;
      submitButton.textContent = "Verifying sign-in…";
      showLoginMessage("");

      try {
        const { data, error } = await client.auth.signInWithPassword({
          email: emailInput.value.trim(),
          password: passwordInput.value
        });
        if (error) {
          showLoginMessage("Sign-in failed. Check your email and password, then try again.");
          return;
        }

        const membership = await isSingleStoreMember(data.user.id);
        if (!membership) {
          const { error: signOutError } = await client.auth.signOut({ scope: "local" });
          if (signOutError) console.error("Could not clear an account without store access.", signOutError);
          showLoginMessage("This account is not assigned to exactly one store. Ask the store owner for access.");
          return;
        }

        redirectToPos();
      } catch (error) {
        console.error("Store sign-in could not be verified.", error);
        showLoginMessage("We could not verify store access. Check your connection and try again.");
      } finally {
        submitButton.disabled = false;
        submitButton.textContent = "Sign in securely";
      }
    });

    client.auth.getSession()
      .then(async ({ data, error }) => {
        if (error) {
          console.error("Could not check the existing sign-in session.", error);
          return;
        }
        if (!data.session) return;

        try {
          const membership = await isSingleStoreMember(data.session.user.id);
          if (membership) {
            redirectToPos();
            return;
          }
          const { error: signOutError } = await client.auth.signOut({ scope: "local" });
          if (signOutError) {
            console.error("Could not clear an account without store access.", signOutError);
            showLoginMessage("This account has no store access, and its session could not be cleared. Close this browser tab and contact the store owner.");
            return;
          }
          showLoginMessage("This account is not assigned to exactly one store. Ask the store owner for access.");
        } catch (sessionError) {
          console.error("Could not verify the existing account's store access.", sessionError);
          showLoginMessage("We could not verify store access. Check your connection and try again.");
        }
      })
      .catch(error => {
        console.error("Could not check the existing sign-in session.", error);
        showLoginMessage("We could not verify store access. Check your connection and try again.");
      });

    return;
  }

  if (page === "entry") {
    if (!client) {
      redirectToLogin();
      return;
    }

    client.auth.getSession()
      .then(async ({ data, error }) => {
        if (error) {
          console.error("Could not verify the register session.", error);
          redirectToLogin();
          return;
        }
        if (!data.session) {
          redirectToLogin();
          return;
        }

        try {
          const membership = await isSingleStoreMember(data.session.user.id);
          if (membership) {
            window.location.replace(`pos.html${safeWorkspaceHash(window.location.hash)}`);
            return;
          }
          const { error: signOutError } = await client.auth.signOut({ scope: "local" });
          if (signOutError) console.error("Could not clear an account without store access.", signOutError);
          redirectToLogin();
        } catch (error) {
          console.error("Could not verify store access for this register.", error);
          redirectToLogin();
        }
      })
      .catch(error => {
        console.error("Could not verify the register session.", error);
        redirectToLogin();
      });
    return;
  }

  if (page !== "pos") return;

  const showLockedPage = message => {
    const panel = document.createElement("main");
    panel.className = "auth-lock-screen";
    const heading = document.createElement("h1");
    heading.textContent = "POS is locked";
    const detail = document.createElement("p");
    detail.textContent = message;
    const link = document.createElement("a");
    link.href = "login.html";
    link.textContent = "Return to sign in";
    panel.append(heading, detail, link);
    document.body.replaceChildren(panel);
    document.documentElement.dataset.authReady = "true";
  };

  if (!client) {
    redirectToLogin();
    return;
  }

  const protectPos = async () => {
    const { data, error } = await client.auth.getSession();
    if (error) throw error;
    if (!data.session) {
      redirectToLogin();
      return;
    }

    const membership = await isSingleStoreMember(data.session.user.id);
    if (!membership) {
      const { error: signOutError } = await client.auth.signOut({ scope: "local" });
      if (signOutError) console.error("Could not clear an account without store access.", signOutError);
      redirectToLogin();
      return;
    }

    const authState = {
      email: data.session.user.email || "Signed-in user",
      role: membership.role,
      storeId: membership.store_id
    };
    window.POS_AUTH_STATE = authState;
    const roleLabel = {
      owner: "Store Owner",
      manager: "Store Manager",
      cashier: "Cashier"
    }[authState.role] || "Store Member";

    document.querySelectorAll("header span, aside span").forEach(element => {
      const text = element.textContent.trim();
      if (text === "Sarah Javier" || text === "Sarah J.") {
        element.textContent = authState.email;
      } else if (text === "Store Manager - Branch #04") {
        element.textContent = roleLabel;
      }
    });

    window.posSignOut = async () => {
      const { error: signOutError } = await client.auth.signOut({ scope: "local" });
      if (signOutError) throw signOutError;
      redirectToLogin();
    };

    client.auth.onAuthStateChange(event => {
      if (event === "SIGNED_OUT") redirectToLogin();
    });
    document.documentElement.dataset.authReady = "true";
  };

  protectPos().catch(error => {
    console.error("The POS could not verify the current session.", error);
    showLockedPage("Your sign-in or store access could not be verified. The register remains unavailable.");
  });
})();
