/* The setup key a provider shows: Base32, often printed in groups and in either case. */
namespace Mauborgne.SetupKey {

    public string normalize (string typed) {
        return typed.replace (" ", "").replace ("-", "").up ();
    }

    public bool is_valid (string typed) {
        var key = normalize (typed);
        var end = key.length;

        while (end > 0 && key[end - 1] == '=') {
            end--;
        }

        // shorter than this is a typing slip, not a key
        if (end < 8) {
            return false;
        }

        for (int i = 0; i < end; i++) {
            if (!(key[i] >= 'A' && key[i] <= 'Z') && !(key[i] >= '2' && key[i] <= '7')) {
                return false;
            }
        }

        return true;
    }
}
