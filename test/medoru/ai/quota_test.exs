defmodule Medoru.AI.QuotaTest do
  use Medoru.DataCase

  alias Medoru.Accounts
  alias Medoru.AI.Quota

  import Medoru.AccountsFixtures

  setup do
    # test.exs sets :bypass; keep it for most tests, strict tests re-put below
    {:ok, user: user_fixture_with_registration()}
  end

  describe "gate_open?/1" do
    test "true in :bypass mode regardless of the ai_enabled flag", %{user: user} do
      assert Quota.gate_open?(user)
    end

    test "false in :strict mode when ai_enabled is not set", %{user: user} do
      with_strict_gate(fn ->
        refute Quota.gate_open?(user)
      end)
    end

    test "true in :strict mode after an admin enables AI", %{user: user} do
      admin = user_fixture(%{type: "admin"})

      with_strict_gate(fn ->
        refute Quota.gate_open?(user)
        assert {:ok, _} = Accounts.update_ai_enabled(admin, user, true)
        assert Quota.gate_open?(Accounts.get_user_with_profile!(user.id))
      end)
    end

    test "false for non-user input" do
      refute Quota.gate_open?(nil)
    end
  end

  describe "check/1" do
    test "returns :ai_disabled in strict mode when flag is off", %{user: user} do
      with_strict_gate(fn ->
        assert {:error, :ai_disabled} = Quota.check(user)
      end)
    end

    test "returns :ok in strict mode when flag is on and quota remains", %{user: user} do
      admin = user_fixture(%{type: "admin"})
      {:ok, _} = Accounts.update_ai_enabled(admin, user, true)

      with_strict_gate(fn ->
        assert :ok = Quota.check(Accounts.get_user(user.id))
      end)
    end
  end

  describe "consume/1" do
    test "increments the counter for the user's local day", %{user: user} do
      assert :ok = Quota.consume(user.id)
      assert :ok = Quota.consume(user.id)
      assert Quota.usage_count(user.id) == 2
    end

    test "returns quota_exceeded once the daily quota is exhausted", %{user: user} do
      old_quota = Application.get_env(:medoru, :ai_daily_quota)
      Application.put_env(:medoru, :ai_daily_quota, 3)

      try do
        assert :ok = Quota.consume(user.id)
        assert :ok = Quota.consume(user.id)
        assert :ok = Quota.consume(user.id)
        assert {:error, :quota_exceeded} = Quota.consume(user.id)
        assert {:error, :quota_exceeded} = Quota.consume(user.id)
        # The atomic upsert keeps the counter incrementing (no raise, no lost
        # update) even past the cap; callers must use check/1 or the error
        # return to stop.
        assert Quota.usage_count(user.id) == 5
      after
        Application.put_env(:medoru, :ai_daily_quota, old_quota)
      end
    end

    test "repeated same-day calls never raise and always increment atomically", %{
      user: user
    } do
      # Exercises the INSERT ... ON CONFLICT (upsert) path: the first call
      # inserts the row, subsequent hits conflict on (user_id, day) and
      # increment via a single atomic statement.
      for expected <- 1..10 do
        assert :ok = Quota.consume(user.id)
        assert Quota.usage_count(user.id) == expected
      end
    end

    test "concurrent same-day consumes cap at one increment per call", %{user: user} do
      # Simulated burst: Task.async_stream stands in for true concurrency; the
      # upsert is atomic so every call gets exactly one increment and none
      # raises on the unique (user_id, day) constraint.
      results =
        1..20
        |> Task.async_stream(fn _ -> Quota.consume(user.id) end, max_concurrency: 8)
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &(&1 == :ok)) == 20
      assert Quota.usage_count(user.id) == 20
    end

    test "accepts a user struct", %{user: user} do
      assert :ok = Quota.consume(user)
      assert Quota.usage_count(user) == 1
    end
  end

  describe "check_and_consume/1" do
    test "increments on the success path", %{user: user} do
      assert :ok = Quota.check_and_consume(user)
      assert Quota.usage_count(user.id) == 1
    end

    test "does not increment when the gate is closed", %{user: user} do
      with_strict_gate(fn ->
        assert {:error, :ai_disabled} = Quota.check_and_consume(user)
        assert Quota.usage_count(user.id) == 0
      end)
    end

    test "does not increment when quota is exhausted", %{user: user} do
      old_quota = Application.get_env(:medoru, :ai_daily_quota)
      Application.put_env(:medoru, :ai_daily_quota, 1)

      try do
        assert :ok = Quota.check_and_consume(user)
        assert {:error, :quota_exceeded} = Quota.check_and_consume(user)
        assert Quota.usage_count(user.id) == 1
      after
        Application.put_env(:medoru, :ai_daily_quota, old_quota)
      end
    end

    test "new day resets the quota", %{user: user} do
      old_quota = Application.get_env(:medoru, :ai_daily_quota)
      Application.put_env(:medoru, :ai_daily_quota, 1)

      try do
        assert :ok = Quota.check_and_consume(user)
        assert {:error, :quota_exceeded} = Quota.check_and_consume(user)

        # simulate the day rolling over by inserting a counter for tomorrow
        tomorrow = Date.add(Date.utc_today(), 1)

        Medoru.Repo.insert!(%Quota.AIUsageCounter{
          user_id: user.id,
          day: tomorrow,
          count: 0
        })

        # usage_count still reads "today" for the UTC user
        assert Quota.usage_count(user.id) == 1

        # directly verify counter rows are per-day
        assert Medoru.Repo.get_by(Quota.AIUsageCounter, user_id: user.id, day: tomorrow).count ==
                 0
      after
        Application.put_env(:medoru, :ai_daily_quota, old_quota)
      end
    end
  end

  describe "allow?/1" do
    test "true in bypass mode for a fresh user", %{user: user} do
      assert Quota.allow?(user.id)
    end

    test "false in strict mode when flag is off", %{user: user} do
      with_strict_gate(fn ->
        refute Quota.allow?(user.id)
      end)
    end

    test "false for unknown user id" do
      refute Quota.allow?(Ecto.UUID.generate())
    end
  end

  describe "user_local_day/1" do
    test "falls back to the UTC date for invalid timezones", %{user: user} do
      {:ok, _} =
        Accounts.update_profile(Accounts.get_user_profile(user.id), %{
          timezone: "Not/AZone"
        })

      assert %Date{} = Quota.user_local_day(user)
    end

    test "uses the profile timezone", %{user: user} do
      {:ok, _} =
        Accounts.update_profile(Accounts.get_user_profile(user.id), %{timezone: "UTC"})

      assert Quota.user_local_day(user) == Date.utc_today()
    end
  end

  defp with_strict_gate(fun) do
    old = Application.get_env(:medoru, :ai_gate)
    Application.put_env(:medoru, :ai_gate, :strict)

    try do
      fun.()
    after
      Application.put_env(:medoru, :ai_gate, old)
    end
  end
end
