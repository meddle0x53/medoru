defmodule Medoru.AI.Quota do
  @moduledoc """
  Per-user AI usage gate and daily quota.

  Two layers control access to AI features:

    1. **Gate** — the `ai_enabled` flag on the user's profile, set only by
       admins via `Medoru.Accounts.update_ai_enabled/3`. The gate can be
       bypassed entirely by configuring `config :medoru, :ai_gate, :bypass`
       (used in dev/test).

    2. **Quota** — a per-user, per-day counter in `ai_usage_counters`. The
       daily limit defaults to 50 and is configurable via
       `config :medoru, :ai_daily_quota, 50`. The "day" is computed in the
       user's local timezone (`user_profiles.timezone`).

  Callers that want to consume quota only after a successful AI call should
  use `check/1` before the call and `consume/1` after success. `check_and_consume/1`
  composes both for simple callers.
  """

  import Ecto.Query, warn: false

  alias Medoru.Accounts
  alias Medoru.Accounts.User
  alias Medoru.Repo

  @type check_result :: :ok | {:error, :ai_disabled | :quota_exceeded}

  defmodule AIUsageCounter do
    @moduledoc """
    Per-user, per-day AI usage counter.
    """
    use Ecto.Schema

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id
    schema "ai_usage_counters" do
      belongs_to :user, Medoru.Accounts.User
      field :day, :date
      field :count, :integer, default: 0
    end
  end

  @doc """
  Returns the configured daily AI quota per user.
  """
  def daily_quota, do: Application.get_env(:medoru, :ai_daily_quota, 50)

  @doc """
  Returns true when the AI gate is open for the user.

  The gate is open when `:ai_gate` is `:bypass` or the user's profile has
  `ai_enabled` set.
  """
  @spec gate_open?(%User{} | any()) :: boolean()
  def gate_open?(%User{} = user) do
    Application.get_env(:medoru, :ai_gate, :strict) == :bypass or Accounts.ai_enabled?(user)
  end

  def gate_open?(_), do: false

  @doc """
  Returns true when the user may make an AI call right now: gate open and
  quota remaining for the user's local day.
  """
  @spec allow?(binary()) :: boolean()
  def allow?(user_id) when is_binary(user_id) do
    case Accounts.get_user(user_id) do
      %User{} = user -> gate_open?(user) and quota_remaining?(user)
      _ -> false
    end
  end

  def allow?(_), do: false

  @doc """
  Checks gate and quota without consuming anything.
  """
  @spec check(%User{}) :: check_result()
  def check(%User{} = user) do
    if gate_open?(user) do
      if quota_remaining?(user), do: :ok, else: {:error, :quota_exceeded}
    else
      {:error, :ai_disabled}
    end
  end

  @doc """
  Consumes one unit of the user's daily quota. Call this only after a
  successful AI call.
  """
  @spec consume(binary() | %User{}) :: :ok | {:error, :quota_exceeded}
  def consume(%User{} = user), do: consume(user.id)

  def consume(user_id) when is_binary(user_id) do
    day = user_local_day_by_id(user_id)
    quota = daily_quota()

    # Atomic upsert: a single INSERT ... ON CONFLICT ... SET count = count + 1
    # statement. Concurrent first-day inserts and concurrent increments cannot
    # raise or lose updates because the row is locked by the upsert itself.
    {1, [%{count: count}]} =
      Repo.insert_all(
        AIUsageCounter,
        [%{id: Ecto.UUID.generate(), user_id: user_id, day: day, count: 1}],
        on_conflict: [inc: [count: 1]],
        conflict_target: [:user_id, :day],
        returning: [:count]
      )

    if count > quota do
      {:error, :quota_exceeded}
    else
      :ok
    end
  end

  @doc """
  Gate check + quota check + consume in one call for simple callers.

  Note: this consumes quota before the AI call happens. If the AI call then
  fails, the unit is still spent. Callers that want to avoid this should use
  `check/1` before the call and `consume/1` after success.
  """
  @spec check_and_consume(%User{}) :: check_result()
  def check_and_consume(%User{} = user) do
    case check(user) do
      :ok ->
        case consume(user.id) do
          :ok -> :ok
          {:error, :quota_exceeded} -> {:error, :quota_exceeded}
        end

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Current usage count for the user's local day (0 if no counter yet).
  """
  @spec usage_count(%User{} | binary()) :: non_neg_integer()
  def usage_count(%User{} = user), do: usage_count(user.id)

  def usage_count(user_id) when is_binary(user_id) do
    case get_counter(user_id, user_local_day_by_id(user_id)) do
      nil -> 0
      %{count: count} -> count
    end
  end

  @doc """
  The current date in the user's local timezone, falling back to the UTC
  date when the timezone is invalid.
  """
  @spec user_local_day(%User{}) :: Date.t()
  def user_local_day(%User{} = user) do
    timezone =
      case user.profile do
        %{timezone: tz} when is_binary(tz) and tz != "" -> tz
        _ -> Accounts.get_user_profile(user.id) && Accounts.get_user_profile(user.id).timezone
      end

    local_day(timezone)
  end

  defp user_local_day_by_id(user_id) do
    timezone =
      case Accounts.get_user_profile(user_id) do
        %{timezone: tz} when is_binary(tz) and tz != "" -> tz
        _ -> "UTC"
      end

    local_day(timezone)
  end

  defp local_day(nil), do: Date.utc_today()

  defp local_day(timezone) do
    DateTime.now!(timezone) |> DateTime.to_date()
  rescue
    _ -> Date.utc_today()
  end

  defp quota_remaining?(%User{} = user) do
    usage_count(user) < daily_quota()
  end

  defp get_counter(user_id, day) do
    Repo.get_by(AIUsageCounter, user_id: user_id, day: day)
  end
end
