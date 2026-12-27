/**
 * Cloud Backup as the D-Bus API sees it: offered to an app's user on a computer where it was never set up, and
 * kept in step without a window where it was.
 */
public interface CloudGate : Object {
    /** True if Cloud Backup was never set up here and the person has not said no to it. */
    public abstract bool can_offer ();

    /** Not to be offered again. */
    public abstract void decline ();

    /** Opens Cloud Backup, and returns when the person is done with it. */
    public abstract async void set_up ();

    /** Brings this computer up to date, if sync is on. Does not hold a request up for long. */
    public abstract async void refresh ();

    /** Sends a change to the cloud, if sync is on. */
    public abstract void push ();
}
