defmodule MedoruWeb.ChatExplainLiveTest do
  use MedoruWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Medoru.AccountsFixtures

  alias Medoru.AI.ChatAssistant
  alias Medoru.Chat
  alias Medoru.Classrooms
  alias Medoru.Encryption

  setup %{conn: conn} do
    original_key = Application.get_env(:medoru, :openai_api_key)
    original_req_opts = Application.get_env(:req, :default_options, [])

    Application.put_env(:medoru, :openai_api_key, "test-key")
    Application.put_env(:req, :default_options, plug: {Req.Test, ChatAssistant})

    on_exit(fn ->
      Application.put_env(:medoru, :openai_api_key, original_key)

      if original_req_opts == [] do
        Application.delete_env(:req, :default_options)
      else
        Application.put_env(:req, :default_options, original_req_opts)
      end
    end)

    %{conn: conn}
  end

  describe "MessagesLive.Show - Explain message" do
    setup %{conn: conn} do
      user_a = user_fixture_with_registration()
      user_b = user_fixture_with_registration()
      {:ok, conv} = Chat.find_or_create_conversation(user_a.id, user_b.id)
      Encryption.store_public_key(user_a.id, <<1>>)
      Encryption.store_public_key(user_b.id, <<2>>)

      %{conn: conn, user_a: user_a, user_b: user_b, conv: conv}
    end

    test "shows Explain on text messages from any sender, but not on deleted or media-only messages",
         %{
           conn: conn,
           user_a: user_a,
           user_b: user_b,
           conv: conv
         } do
      {:ok, other_msg} =
        Chat.store_message(conv.id, user_b.id, Base.encode64(<<1>>), Base.encode64(<<2>>))

      {:ok, own_msg} =
        Chat.store_message(conv.id, user_a.id, Base.encode64(<<3>>), Base.encode64(<<4>>))

      {:ok, image_msg} =
        Chat.store_message(conv.id, user_b.id, Base.encode64(<<5>>), Base.encode64(<<6>>),
          attachment_path: "/uploads/chat_images/photo.jpg",
          attachment_type: "image"
        )

      {:ok, deleted_msg} =
        Chat.store_message(conv.id, user_b.id, Base.encode64(<<7>>), Base.encode64(<<8>>))

      {:ok, _} = Chat.delete_message(deleted_msg.id, user_b.id)

      {:ok, view, _html} = conn |> log_in_user(user_a) |> live(~p"/messages/#{conv.id}")

      assert has_element?(
               view,
               "[data-action='explain-message'][data-message-id='#{other_msg.id}']"
             )

      assert has_element?(
               view,
               "[data-action='explain-message'][data-message-id='#{own_msg.id}']"
             )

      refute has_element?(
               view,
               "[data-action='explain-message'][data-message-id='#{image_msg.id}']"
             )

      refute has_element?(
               view,
               "[data-action='explain-message'][data-message-id='#{deleted_msg.id}']"
             )
    end

    test "explain_message opens a read-only explanation modal and replace uses the translation",
         %{
           conn: conn,
           user_a: user_a,
           user_b: user_b,
           conv: conv
         } do
      {:ok, _} =
        Medoru.Social.upsert_relation(user_a.id, user_b.id, %{
          "relationship_type" => "close-friend",
          "address_style" => "casual",
          "description" => "Old friend from school",
          "nicknames" => ["Mari"]
        })

      user_b = Medoru.Repo.preload(user_b, :profile)
      {:ok, _} = Medoru.Accounts.update_profile(user_b.profile, %{display_name: "Mari"})
      {:ok, _} = Medoru.Accounts.update_profile(user_b.profile, %{gender: 1})

      {:ok, msg} =
        Chat.store_message(conv.id, user_b.id, Base.encode64(<<1>>), Base.encode64(<<2>>))

      Req.Test.stub(ChatAssistant, fn req_conn ->
        {:ok, body, req_conn} = Plug.Conn.read_body(req_conn)
        system_prompt = Jason.decode!(body)["messages"] |> hd() |> Map.get("content")

        assert system_prompt =~ "Previous messages:"
        assert system_prompt =~ "Other: おはよう！"
        assert system_prompt =~ "Me: おはようございます"
        assert system_prompt =~ "Message author:"
        assert system_prompt =~ "Name: Mari"
        assert system_prompt =~ "Gender: Female"
        assert system_prompt =~ "Description: Old friend from school"

        Req.Test.json(req_conn, %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "translation" => "Excuse me for leaving before you.",
                    "explanation" =>
                      "- **失礼します**: polite expression\n\n<script>alert(1)</script>Used at work."
                  })
              }
            }
          ]
        })
      end)

      {:ok, view, _html} = conn |> log_in_user(user_a) |> live(~p"/messages/#{conv.id}")

      html =
        render_hook(view, "explain_message", %{
          "message_id" => msg.id,
          "content" => "お先に失礼します",
          "context" => [
            %{"role" => "other", "text" => "おはよう！"},
            %{"role" => "user", "text" => "おはようございます"}
          ]
        })

      assert has_element?(view, "#ai-response-modal .markdown-content li strong", "失礼します")
      assert html =~ "&lt;script&gt;"
      refute html =~ "<script>alert(1)</script>"
      assert has_element?(view, "button[phx-click='replace_ai_translation']")
      refute has_element?(view, "button[phx-click='send_ai_response']")
      refute has_element?(view, "button[phx-click='regenerate_ai_response']")
      refute has_element?(view, "form[phx-change='update_ai_response']")

      view
      |> element("button[phx-click='replace_ai_translation']")
      |> render_click()

      assert_push_event(view, "replace_message_translation", %{
        message_id: message_id,
        translation: "Excuse me for leaving before you."
      })

      assert message_id == msg.id
      refute has_element?(view, "#ai-response-modal")
    end

    test "explaining my own message omits the author relation", %{
      conn: conn,
      user_a: user_a,
      conv: conv
    } do
      {:ok, own_msg} =
        Chat.store_message(conv.id, user_a.id, Base.encode64(<<3>>), Base.encode64(<<4>>))

      Req.Test.stub(ChatAssistant, fn req_conn ->
        {:ok, body, req_conn} = Plug.Conn.read_body(req_conn)
        system_prompt = Jason.decode!(body)["messages"] |> hd() |> Map.get("content")

        refute system_prompt =~ "Message author:"

        Req.Test.json(req_conn, %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "translation" => "See you tomorrow.",
                    "explanation" => "Casual."
                  })
              }
            }
          ]
        })
      end)

      {:ok, view, _html} = conn |> log_in_user(user_a) |> live(~p"/messages/#{conv.id}")

      html =
        render_hook(view, "explain_message", %{
          "message_id" => own_msg.id,
          "content" => "また明日",
          "context" => []
        })

      assert html =~ "Casual."
    end
  end

  describe "ClassroomLive.Show - Explain chat message" do
    setup %{conn: conn} do
      teacher = user_fixture()
      member = user_fixture()
      conn = log_in_user(conn, member)

      {:ok, classroom} =
        Classrooms.create_classroom(%{
          name: "Explain Classroom",
          description: "Test classroom chat",
          teacher_id: teacher.id
        })

      {:ok, membership} = Classrooms.apply_to_join(classroom.id, member.id)
      {:ok, _} = Classrooms.approve_membership(membership)

      conversation = Chat.get_classroom_conversation(classroom.id)

      %{
        conn: conn,
        member: member,
        teacher: teacher,
        classroom: classroom,
        conversation: conversation
      }
    end

    test "renders Explain on classroom messages and replaces view text with translation", %{
      conn: conn,
      teacher: teacher,
      classroom: classroom,
      conversation: conversation
    } do
      {:ok, msg} =
        Chat.store_plaintext_message(conversation.id, teacher.id, "今日も頑張りましょう！")

      Req.Test.stub(ChatAssistant, fn req_conn ->
        Req.Test.json(req_conn, %{
          "choices" => [
            %{
              "message" => %{
                "content" =>
                  Jason.encode!(%{
                    "translation" => "Let's do our best today too!",
                    "explanation" => "頑張りましょう is the polite volitional form of 頑張る."
                  })
              }
            }
          ]
        })
      end)

      {:ok, view, html} = live(conn, ~p"/classrooms/#{classroom.id}?tab=chat")

      assert html =~ "今日も頑張りましょう！"
      assert has_element?(view, "[data-action='explain-message'][data-message-id='#{msg.id}']")

      html =
        render_hook(view, "explain_message", %{
          "message_id" => msg.id,
          "content" => "今日も頑張りましょう！"
        })

      assert html =~ "頑張りましょう is the polite volitional form of 頑張る."
      assert has_element?(view, "#ai-response-modal[data-mode='explain']")
      assert has_element?(view, "button[phx-click='replace_ai_translation']")

      view
      |> element("button[phx-click='replace_ai_translation']")
      |> render_click()

      assert_push_event(view, "replace_message_translation", %{
        message_id: message_id,
        translation: "Let's do our best today too!"
      })

      assert message_id == msg.id
      refute has_element?(view, "#ai-response-modal")
    end
  end
end
