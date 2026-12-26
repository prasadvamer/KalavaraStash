module KalavaraStash
  # Coloured numbers for lists and their buttons: 1️⃣ 2️⃣ ... 🔟 1️⃣1️⃣
  # Telegram has no coloured text, so each digit is an emoji.
  module Numbers
    KEYCAP = "️⃣".freeze # turns the digit before it into an emoji
    EMOJI = /(?:\d#{KEYCAP})+|🔟/

    def self.emoji(number)
      number == 10 ? "🔟" : number.to_s.gsub(/\d/) { |digit| digit + KEYCAP }
    end
  end
end
