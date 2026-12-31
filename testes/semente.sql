-- Pessoas e registros inventados para os testes. A senha de todos é Senha-Forte1 e só existe no banco de ensaio.
insert into pneus.usuarios (id, email, nome, senha, admin, perms, trocar)
  select v.id, v.email, v.nome, extensions.crypt('Senha-Forte1', extensions.gen_salt('bf', 4)), v.admin, v.perms::jsonb, false from (values
    ('dono', 'dono@teste.com', 'Dono Teste', true, '{}'),
    ('ve', 've@teste.com', 'So Consulta', false, '{"acidentes": ["ver"]}'),
    ('cria', 'cria@teste.com', 'Quem Lanca', false, '{"acidentes": ["ver", "criar"], "borracharia": ["ver", "criar"]}'),
    ('nada', 'nada@teste.com', 'Sem Modulo', false, '{"vencimentos": ["ver"]}')) v(id, email, nome, admin, perms);
insert into frota.usuarios_perfis (id_usuario, nome, perfil) values ('u-dono', 'Dono Teste', 'Administrador');
insert into pneus.est_colaboradores (id, nome, matricula, funcao, admissao) values ('zz1', 'MOTORISTA TESTE', '99999901', 'MOTORISTA COLETA', '2020-02-03'), ('zz2', 'AJUDANTE TESTE', '99999902', 'COLETOR', '2021-02-03');
insert into pneus.vencimentos (tipo, alvo, validade, por) values ('cnh', 'zz1', '2031-05-06', 'Teste');
update frota.veiculos set chassi = 'CHASSI-DE-TESTE', renavam = '00000000001' where prefixo = 'D-001';
insert into pneus.acidentes (id, data, hora, veiculo, frota, placa, motorista, local, descricao, bo, t_nome, t_telefone, t_placa, t_modelo, criado_por)
  values ('ac1', pneus.est_hoje() - 1, '08:20', 'dv01', 'D-001', 'DEM0B01', 'Motorista Teste', 'Rua Um, 10', repeat('O condutor fazia uma manobra quando a traseira tocou a porta do veículo parado. ', 9), 'B-77', 'Terceiro Teste', '31000000000', 'ABC1D23', 'Modelo Um', 'Dono Teste');
insert into pneus.acid_anexos (acidente, tipo, nome, mime, arquivo, por) values ('ac1', 'cnh', 'cnh.pdf', 'application/pdf', '\x255044462d312e34'::bytea || decode(repeat('41', 60), 'hex'), 'Dono Teste'), ('ac1', 'bo', 'bo.pdf', 'application/pdf', '\x255044462d312e35'::bytea || decode(repeat('42', 60), 'hex'), 'Dono Teste');
insert into pneus.lavagens (id, veiculo, situacao, data, inicio, fim, km, responsavel, tipo, criado_por, criado_papel, concluido_em, concluido_por, concluido_papel)
  select 'LV' || n, 'dv0' || n, 'concluida', pneus.est_hoje() - 2, '08:00', '09:00', 1000 + n, 'Pessoa Teste', 'completa', 'Dono Teste', 'gestor', now(), 'Dono Teste', 'gestor' from generate_series(1, 3) n;
insert into pneus.lavagem_fotos (lavagem, etapa, imagem, origem, enviada_por, papel) select 'LV' || n, e, '\xffd8ff'::bytea || decode(md5(n || e), 'hex'), 'camera', 'Dono Teste', 'gestor' from generate_series(1, 3) n, unnest(array['antes', 'depois']) e;
