/**
 * Cloud Backup as the D-Bus API sees it: offered to an app's user on a computer where it was never set up, and
 * kept in step without a window where it was.
 */
public interface CloudGate : Object {
    /** True if Cloud Backup was never set up here and the person has not said no to it. */
    public abstract bool can_offer ();

    /** "on" if sync is on here, "off" if not, "unavailable" if this build has no Cloud Backup. */
    public abstract string status ();

    /** Whether an app offers Cloud Backup to the person itself, so that Mauborgne does not on its requests. */
    public abstract bool handled_by (string app_id);

    public abstract void mark_handled (string app_id);

    /** Not to be offered again. */
    public abstract void decline ();

    /** Takes the person through turning Cloud Backup sync on, and returns when that is done or they give up. */
    public abstract async void set_up ();

    /** Brings this computer up to date, if sync is on. Does not hold a request up for long. */
    public abstract async void refresh ();

    /** Sends a change to the cloud, if sync is on. */
    public abstract void push ();
}
