defmodule Medoru.Accounts.UserProfile do
  @moduledoc """
  User profile schema for display name, avatar, bio, and preferences.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "user_profiles" do
    field :display_name, :string
    field :avatar, :string
    field :bio, :string
    field :timezone, :string, default: "UTC"
    field :daily_goal, :integer, default: 10
    field :theme, :string, default: "light"
    field :locale, :string, default: "en"
    field :push_notifications_enabled, :boolean, default: false
    field :chat_enter_sends, :boolean, default: true
    field :convert_emoticons, :boolean, default: true
    field :notify_messaging, :boolean, default: true
    field :notify_white_board, :boolean, default: true
    field :notify_achievements, :boolean, default: true
    field :is_public, :boolean, default: true
    field :safety, :boolean, default: true
    field :ai_enabled, :boolean, default: false

    field :daily_test_step_types, {:array, :string},
      default: ["word_to_meaning", "word_to_reading", "reading_text", "image_to_meaning"]

    field :show_japanese_meanings, :boolean, default: false
    field :show_bulgarian_meanings, :boolean, default: false
    field :show_english_meanings, :boolean, default: false

    field :age, :integer
    field :gender, :integer
    field :location, :string

    belongs_to :user, Medoru.Accounts.User
    belongs_to :featured_badge, Medoru.Gamification.Badge

    timestamps(type: :utc_datetime)
  end

  @gender_values [0, 1, 2]

  @doc false
  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [
      :display_name,
      :avatar,
      :bio,
      :timezone,
      :daily_goal,
      :theme,
      :push_notifications_enabled,
      :chat_enter_sends,
      :convert_emoticons,
      :daily_test_step_types,
      :show_japanese_meanings,
      :show_bulgarian_meanings,
      :show_english_meanings,
      :age,
      :gender,
      :location,
      :notify_messaging,
      :notify_white_board,
      :notify_achievements,
      :is_public,
      :safety,
      :locale
    ])
    |> validate_length(:display_name, min: 1, max: 50)
    |> validate_length(:bio, max: 500)
    |> validate_inclusion(:theme, ["light", "dark", "system"])
    |> validate_inclusion(:locale, ["en", "bg", "ja"])
    |> validate_number(:daily_goal, greater_than: 0, less_than_or_equal_to: 100)
    |> validate_number(:age, greater_than_or_equal_to: 1, less_than_or_equal_to: 120)
    |> validate_inclusion(:gender, @gender_values)
    |> validate_length(:location, max: 100)
    |> validate_daily_test_step_types()
    |> unique_constraint(:display_name,
      name: :user_profiles_display_name_index,
      message: "is already taken"
    )
  end

  @doc """
  Changeset for toggling the AI feature gate. Not part of the public
  `changeset/2` — only admins may set this via `Accounts.update_ai_enabled/3`.
  """
  def ai_enabled_changeset(profile, attrs) do
    profile
    |> cast(attrs, [:ai_enabled])
    |> validate_required([:ai_enabled])
  end

  defp validate_daily_test_step_types(changeset) do
    types = get_field(changeset, :daily_test_step_types) || []

    valid_types = [
      "word_to_meaning",
      "word_to_reading",
      "reading_text",
      "image_to_meaning",
      "kanji_writing",
      "meaning_to_word",
      "meaning_to_text"
    ]

    if types == [] do
      add_error(changeset, :daily_test_step_types, "must select at least one question type")
    else
      invalid = Enum.reject(types, &(&1 in valid_types))

      if invalid != [] do
        add_error(changeset, :daily_test_step_types, "contains invalid question types")
      else
        changeset
      end
    end
  end
end
