/** Has the person prove it is them before a saved password is shown, copied or changed. Good for a minute. */
public class Mauborgne.ConfirmIdentity : Object {

    private const int64 GRACE_US = 60 * 1000000;

    public Trust trust { get; construct; }

    private int64 confirmed_at = 0;

    public ConfirmIdentity (Trust trust) {
        Object (trust: trust);
    }

    /** False if the person said no; throws if this computer should be able to ask and cannot. */
    public async bool confirm () throws Error {
        if (confirmed_at != 0 && get_monotonic_time () - confirmed_at < GRACE_US) {
            return true;
        }

        // Generic without its polkit policy cannot ask: the unlocked keyring is the protection, as for passcodes
        if (!trust.can_remember) {
            try {
                var session = yield Bus.get (BusType.SESSION);
                yield trust.identify (session, session.unique_name);
            } catch (CredentialError.UNAVAILABLE e) {
                return true;
            }
        }

        if (!yield trust.verify ()) {
            return false;
        }

        confirmed_at = get_monotonic_time ();

        return true;
    }
}
