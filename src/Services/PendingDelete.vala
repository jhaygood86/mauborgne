/*
 * A deletion that can still be undone: the passcode leaves the list at once and is only really removed a few
 * seconds later, or when the window closes.
 */
public class Mauborgne.PendingDelete : Object {

    /** How long Undo is offered. */
    public const uint SECONDS = 8;

    /** The deletion was made final or taken back, so the list should be read again. */
    public signal void changed ();

    public OneTimePad? pad { get; private set; }

    private uint timer = 0;

    /** The identity to leave out of the list, or an empty string. */
    public string hidden {
        owned get {
            return pad != null ? pad.identity : "";
        }
    }

    public void start (OneTimePad target) {
        // one at a time: an earlier one is made final first
        commit.begin ();

        pad = target;
        timer = Timeout.add_seconds (SECONDS, () => {
            timer = 0;
            commit.begin ();

            return Source.REMOVE;
        });
        changed ();
    }

    public void undo () {
        stop ();
        pad = null;
        changed ();
    }

    public async void commit () {
        var target = pad;

        if (target == null) {
            return;
        }

        stop ();
        pad = null;

        // the application must outlive the removal if the window has just closed
        var app = GLib.Application.get_default ();

        if (app != null) {
            app.hold ();
        }

        yield OneTimePadLibrary.get_default ().remove (target);
        changed ();

        if (app != null) {
            app.release ();
        }
    }

    private void stop () {
        if (timer != 0) {
            Source.remove (timer);
            timer = 0;
        }
    }
}
