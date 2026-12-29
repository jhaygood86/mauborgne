int main (string[] args) {
#if ORBYLIS
    // before anything is drawn: the key is only given without a prompt to a process that has mapped no other code
    AppServicesVaultKeys.hide_memory ();

    var source = SettingsSchemaSource.get_default ();
    var state = source != null && source.lookup ("io.github.jhaygood86.mauborgne", true) != null
        ? (VaultState) new SettingsVaultState (new Settings ("io.github.jhaygood86.mauborgne"))
        : null;
    var vault = new Vault (new AppServicesVaultKeys (), state);
    Vault.set_default (vault);
    vault.open_silently ();
#endif

    return new MauborgneApp ().run (args);
}
