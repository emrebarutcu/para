-- 1.6.0 geçişi: atlanan tekrarlar ("yalnızca bu ay olmadı"; tablolar.sql'in "Atlanan tekrarlar" bölümüyle aynı;
-- sıfırdan kurulumda tablolar.sql yeter). Yalnızca boş olabilen iki sütun eklenir, veriye dokunmaz; yeni istemci bu
-- sütunları yazdığı için sürümden önce çalışmalıdır. Eski istemciler sütunu bilmez ama silmez (yazma yalnızca gönderilen
-- sütunları değiştirir; atlananı da sayarlar). Yeniden çalıştırmak zararsızdır. Son sorgu sonucu gösterir.
alter table entries add column if not exists repeat_skip date[] check (repeat_skip is null or cardinality(repeat_skip) between 1 and 120);
alter table purchases add column if not exists repeat_skip date[] check (repeat_skip is null or cardinality(repeat_skip) between 1 and 120);
notify pgrst, 'reload schema';

select table_name as tablo, column_name as sutun, data_type as tur
from information_schema.columns
where table_schema = 'public' and column_name = 'repeat_skip';
