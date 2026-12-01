import unittest


class ActivityTest(unittest.TestCase):
    def test_counts_completed_restock_trips_and_store_entries_not_walking_steps(self):
        from moria_playtest.recorder import Activity
        activity = Activity()
        for depth, mode, layer, reason, store in [
            (0, "COMMAND", "restock", "short of Resist Heat with 1234 gold: walk for a restock", None),
            (0, "COMMAND", "restock", "short of Resist Heat with 1234 gold: descend for a restock", None),
            (1, "COMMAND", "restock", "back to town for the stores' restock", None),
            (1, "COMMAND", "restock", "back to town for the stores' restock", None),
            (0, "COMMAND", "shop", "walk to temple", None),
            (0, "STORE", "shop", "buy", 3),
            (0, "STORE", "shop", "offer", 3),
            (0, "COMMAND", "walk", "leave", None),
            (0, "STORE", "shop", "buy", 3),
        ]:
            activity.note(depth, mode, {"layer": layer, "reason": reason, "store": store})
        self.assertEqual(activity.summary()["restock_trips"], {"Resist Heat": 1})
        self.assertEqual(activity.summary()["store_visits"], {"3": 2})
        self.assertEqual(activity.summary()["layers"]["restock"], 4)

    def test_incomplete_trip_and_unrelated_town_return_do_not_count_as_restock(self):
        from moria_playtest.recorder import Activity
        activity = Activity()
        activity.note(0, "COMMAND", {"layer": "restock", "reason": "short of Healing with 9 gold"})
        activity.note(0, "COMMAND", {"layer": "shop", "reason": "buy"})
        self.assertEqual(activity.summary()["restock_trips"], {})
        activity.note(5, "COMMAND", {"layer": "recall"})
        activity.note(0, "COMMAND", {"layer": "shop"})
        self.assertEqual(activity.summary()["restock_trips"], {})
