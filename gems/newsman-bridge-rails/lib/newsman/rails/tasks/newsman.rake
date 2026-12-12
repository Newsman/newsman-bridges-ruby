# frozen_string_literal: true

namespace :newsman do
  desc "Check the NewsMAN configuration and the connection to NewsMAN"
  task doctor: :environment do
    abort "NewsMAN is not ready: see above." unless Newsman::Rails::Tasks.doctor
  end

  desc "List the NewsMAN lists of the account"
  task lists: :environment do
    Newsman::Rails::Tasks.lists
  end

  desc "Import subscribers from a CSV file: FILE=subscribers.csv [LIST_ID=12345] [SEGMENTS=tag_vip,7] [SEPARATOR=;]"
  task import: :environment do
    segments = ENV.fetch("SEGMENTS", "").split(",").map(&:strip).reject(&:empty?)
    Newsman::Rails::Tasks.import(ENV.fetch("FILE", nil), list_id: ENV.fetch("LIST_ID", nil),
                                                         segments: segments.empty? ? nil : segments,
                                                         separator: ENV.fetch("SEPARATOR", ","))
  end
end
