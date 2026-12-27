/* What the Cloud Backup dialogs answer with, the same in both builds. */

namespace Mauborgne.CloudUi {

    /** The "sign in or sign up" prompt after a license problem. */
    public enum SignInChoice {
        NOT_NOW,
        SIGN_IN,
        SIGN_UP
    }

#if OCULUS
    /** What to do about having no Oculus Desktop account. */
    public enum AccountChoice {
        CANCEL,
        PORTAL,
        OPEN_SETTINGS
    }
#endif
}

public enum CloudPasswordMode {
    /** Back up, restore or delete with the existing password. */
    ENTER,
    /** First backup: choose a password and confirm it. */
    CREATE,
    /** Replace the password: the current one, then the new one twice. */
    CHANGE
}

public enum CloudBackupChoice {
    NONE,
    BACK_UP,
    RESTORE,
    CHANGE_PASSWORD,
    DELETE,
    SYNC_NOW,
    TURN_SYNC_ON,
    TURN_SYNC_OFF
}
