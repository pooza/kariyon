module Kariyon
  # 毎分の切り替え（bin/kariyon.rb）と rake の作業が、同じ時に公開先を触らないための lock（#318）。
  class Lock
    # 前の回が終わらずに飛ばした回が、これだけ続くごとに error で残す（#317）。
    SKIP_LIMIT = 5

    attr_reader :dir

    def initialize(dir)
      @dir = dir
      @logger = Logger.new
    end

    def path
      return File.join(dir, 'kariyon.lock')
    end

    def skip_count_path
      return File.join(dir, 'kariyon.skipped')
    end

    # lock を取って block を流す。wait: false なら、取れなかったときは流さずに nil を返す。
    # ⚠ 同じプロセスの中で入れ子にしない（開き直した lock は、自分の lock とも衝突する）。
    # 読み込みだけで開く。lock ファイルは root の cron が作ることが多く（root の 644）、
    # rake を流すサイトのアカウントは書き込みでは開けない。flock は読み込みだけの fd でも効く。
    def synchronize(wait: true)
      File.open(path, File::RDONLY | File::CREAT, 0o644) do |file|
        mode = File::LOCK_EX
        mode |= File::LOCK_NB unless wait
        return nil unless file.flock(mode)
        return yield
      end
    end

    def record_skip
      count = File.exist?(skip_count_path) ? File.read(skip_count_path).to_i + 1 : 1
      File.write(skip_count_path, count.to_s)
      return unless (count % SKIP_LIMIT).zero?
      @logger.error(error: "前の回が終わらず、#{count}回続けて切り替えを飛ばしました。", lock: path)
    rescue => e
      @logger.error(error: e)
    end

    def clear_skip
      FileUtils.rm_f(skip_count_path)
    rescue => e
      @logger.error(error: e)
    end
  end
end
