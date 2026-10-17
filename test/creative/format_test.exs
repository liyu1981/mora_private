defmodule Mora.Creative.FormatTest do
  use ExUnit.Case, async: true

  alias Mora.Creative.Format

  test "values/0 lists the formats a creative may declare" do
    assert Format.values() == [:image, :native, :video, :html]
  end

  describe "validate/2" do
    test "image requires an image" do
      assert {:error, message} = Format.validate(:image, %{})
      assert message =~ "image"
      assert :ok = Format.validate(:image, %{"image" => "https://example.com/i.png"})
    end

    test "native requires a headline and a body" do
      assert {:error, message} = Format.validate(:native, %{"headline" => "hi"})
      assert message =~ "body"
      assert :ok = Format.validate(:native, %{"headline" => "hi", "body" => "there"})
    end

    test "video requires a file or a VAST tag" do
      assert {:error, message} = Format.validate(:video, %{"poster" => "x"})
      assert message =~ "video_url"
      assert :ok = Format.validate(:video, %{"vast_tag" => "https://example.com/vast"})
      assert :ok = Format.validate(:video, %{"video_url" => "https://example.com/v.mp4"})
    end

    test "html requires a snippet or a tag URL" do
      assert {:error, _message} = Format.validate(:html, %{})
      assert :ok = Format.validate(:html, %{"html" => "<div></div>"})
      assert :ok = Format.validate(:html, %{"tag_url" => "https://example.com/tag"})
    end

    test "atom and string keys are both accepted" do
      assert :ok = Format.validate(:image, %{image: "https://example.com/i.png"})
    end

    test "a nil or unknown format is treated as image" do
      assert :ok = Format.validate(nil, %{"image" => "https://example.com/i.png"})
      assert {:error, _message} = Format.validate(nil, %{})
    end

    test "a non-map spec is refused" do
      assert {:error, _message} = Format.validate(:image, "nope")
    end
  end

  describe "render/2" do
    test "strips the recall terms and tags the format" do
      rendered =
        Format.render(:native, %{
          "headline" => "hi",
          "keywords" => ["k"],
          "categories" => ["c"],
          "custom" => 1
        })

      assert rendered["format"] == "native"
      refute Map.has_key?(rendered, "keywords")
      refute Map.has_key?(rendered, "categories")
      # keys the format does not model still reach the caller
      assert rendered["custom"] == 1
    end

    test "defaults to image when the format is missing or unknown" do
      assert Format.render(nil, %{})["format"] == "image"
      assert Format.render("banner", %{})["format"] == "image"
    end
  end
end
