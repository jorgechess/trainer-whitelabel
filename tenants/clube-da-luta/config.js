// Configuração pública do login. Nada aqui é segredo: a publishable key pode ficar no site.
// O client secret do Google e do Discord NUNCA entra aqui; ele fica só no painel do Supabase.
window.CDL_CONFIG = {
  supabaseUrl: "https://mlhsilzeklwfvvcjedve.supabase.co",
  supabaseKey: "sb_publishable_MykmSZNMogckydGz1BTohQ__nFt1Uat",
  clube: "clube-da-luta",
  // Client ID do Google (público, não é segredo). O mesmo que está em Supabase > Google > Client IDs.
  googleClientId: "988825740193-kbquej5rtqjq2gp1sbj1po68aos4tbc1.apps.googleusercontent.com"
};
